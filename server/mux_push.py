"""skip bridge setup and pre-portal history on the way from synapse to sygnal."""

import logging
from importlib.metadata import PackageNotFoundError, version

logger = logging.getLogger(__name__)

# these are the appservice namespaces reserved by this inventory.
NETWORKS = ("instagram", "linkedin", "whatsapp")
# allow the live message that caused the bridge to create a room.
CREATION_GRACE_MS = 60_000


async def should_skip(api, user_id, event):
    local, _, domain = event.sender.partition(":")
    if domain != api.server_name:
        return False

    network = next(
        (n for n in NETWORKS if local == f"@{n}bot" or local.startswith(f"@{n}_")),
        None,
    )
    if network is None:
        return False
    bot = f"@{network}bot:{domain}"
    from_bot = event.sender == bot

    # mautrix also confirms a successful matrix-side chat request via a bot
    # or ghost notice. keep warnings, errors, and ordinary help messages.
    if event.type == "m.room.message" and event.content.get("msgtype") == "m.notice":
        body = event.content.get("body")
        if body == "Private chat portal created":
            return True
        if from_bot and isinstance(body, str) and body.startswith("Successfully created portal room "):
            return True

    if from_bot:
        if not (
            event.type == "m.room.member"
            and event.content.get("membership") == "invite"
            and event.get("state_key") == user_id
        ):
            return False
    else:
        if event.type not in ("m.room.message", "m.sticker", "m.reaction", "m.room.encrypted"):
            return False
        # normal live traffic needs no room-state query. received_ts is the
        # server's original receipt timestamp, stable even on a gateway retry.
        received = event.internal_metadata.received_ts
        if received and event.origin_server_ts >= received - CREATION_GRACE_MS:
            return False

    # look up only the initial creator and bridge metadata. never use the
    # time of the push attempt, which can be hours after a gateway failure.
    state = await api.get_room_state(event.room_id, [("m.room.create", ""), ("m.bridge", None)])
    created = state.get(("m.room.create", ""))
    if (
        not created
        or created.sender != bot
        or not any(
            kind == "m.bridge" and info.sender == bot and info.content.get("bridgebot") == bot
            for (kind, _), info in state.items()
        )
    ):
        return False
    if from_bot:
        return 0 <= event.origin_server_ts - created.origin_server_ts <= CREATION_GRACE_MS
    return 0 < event.origin_server_ts < created.origin_server_ts - CREATION_GRACE_MS


class MuxPush:
    def __init__(self, config, api):
        # synapse has no public per-push veto. its factory is per homeserver,
        # initialized before modules load and started after all modules load.
        try:
            supported = version("matrix-synapse") == "1.164.0"
        except PackageNotFoundError:
            supported = False
        if not supported:
            logger.warning("mux push filter disabled for an untested synapse version")
            return

        from synapse.push.httppusher import HttpPusher

        types = api._pusherpool.pusher_factory.pusher_types
        if types.get("http") is not HttpPusher:
            logger.warning("mux push filter disabled for a custom http pusher")
            return

        class MuxHttpPusher(HttpPusher):
            async def dispatch_push_event(self, event, tweaks, badge):
                try:
                    if await should_skip(api, self.user_id, event):
                        # successful processing with no rejected pushkeys
                        return []
                except Exception:  # noqa: BLE001 - classification must never interrupt delivery
                    logger.warning("mux push filter could not classify event, forwarding")
                return await super().dispatch_push_event(event, tweaks, badge)

        def create_pusher(hs, registration):
            cls = MuxHttpPusher if registration.app_id in config["app_ids"] else HttpPusher
            return cls(hs, registration)

        types["http"] = create_pusher
