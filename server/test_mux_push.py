# /// script
# requires-python = ">=3.13,<3.14"
# dependencies = ["matrix-synapse==1.164.0", "pyyaml"]
# ///
"""exercise the pinned synapse pusher with a recording gateway and no network calls."""

from pathlib import Path
from types import SimpleNamespace
from unittest import IsolatedAsyncioTestCase, main
from unittest.mock import AsyncMock, Mock, patch

import yaml
from synapse.events import make_event_from_dict
from synapse.push import PusherConfig
from synapse.push.httppusher import HttpPusher
from synapse.push.pusher import PusherFactory
from synapse.storage.databases.main.event_push_actions import HttpPushAction
from synapse.util.module_loader import load_module

ROOM = "!portal:local.test"
USER = "@test:local.test"
CREATED = 1_800_000_000_000
APP = "com.ramimaalouf.multiplexer.ios"
INVENTORY = Path(__file__).parent / "inventory/host_vars/matrix.ramimaalouf.com/config.yml"
MODULE = yaml.safe_load(INVENTORY.read_text())["matrix_synapse_modules"][0]


def event(sender, kind="m.room.message", timestamp=CREATED, **fields):
    return make_event_from_dict(
        {
            "auth_events": [],
            "prev_events": [],
            "depth": 1,
            "hashes": {},
            "signatures": {},
            "event_id": f"${sender}.{timestamp}:local.test",
            "room_id": ROOM,
            "sender": f"@{sender}:local.test",
            "type": kind,
            "origin_server_ts": timestamp,
            "content": {"body": "message", "msgtype": "m.text"},
            **fields,
        }
    )


class PushTest(IsolatedAsyncioTestCase):
    def setUp(self):
        self.api = SimpleNamespace(server_name="local.test", get_room_state=AsyncMock())
        self.portal("linkedin")
        self.hs = Mock()
        self.hs.config.email.email_enable_notifs = False
        self.hs.config.push.push_jitter_delay_ms = 0
        store = self.hs.get_datastores.return_value.main
        store.get_invited_rooms_for_local_user = AsyncMock(return_value=[])
        store.get_rooms_for_user = AsyncMock(return_value=[ROOM])
        store.get_unread_counts_by_room_for_user = AsyncMock(return_value={ROOM: 1})
        store.get_event = AsyncMock()
        self.post = AsyncMock(return_value={"rejected": []})
        self.hs.get_proxied_blocklisted_http_client.return_value.post_json_get_json = self.post
        self.api._pusherpool = self.hs.get_pusherpool.return_value
        self.pusher = self.create_pusher(APP)

    def create_pusher(self, app_id, *, install=True):
        factory = PusherFactory(self.hs)
        self.api._pusherpool.pusher_factory = factory
        if install:
            module, config = load_module(MODULE, ["modules", "0"])
            module(config, self.api)
        return factory.create_pusher(
            PusherConfig(
                id=1,
                user_name=USER,
                profile_tag="",
                kind="http",
                app_id=app_id,
                app_display_name="Mux",
                device_display_name="Phone",
                pushkey="synthetic",
                ts=CREATED,
                lang="en",
                last_stream_ordering=0,
                last_success=None,
                failing_since=None,
                enabled=True,
                device_id="phone",
                access_token=None,
                data={
                    "format": "event_id_only",
                    "default_payload": {"mux_session": "synthetic-session"},
                    "url": "https://gateway.invalid/_matrix/push/v1/notify",
                },
            )
        )

    def portal(self, name):
        bot = name + "bot"
        self.api.get_room_state.return_value = {
            ("m.room.create", ""): event(bot, "m.room.create", state_key="", content={}),
            ("m.bridge", name): event(
                bot, "m.bridge", state_key=name, content={"bridgebot": f"@{bot}:local.test"}
            ),
        }

    async def push(self, message):
        self.pusher.store.get_event.return_value = message
        action = HttpPushAction(message.event_id, ROOM, 1, ["notify"])
        self.assertTrue(await self.pusher._process_one(action))

    async def new_portal(self):
        await self.push(
            event("linkedinbot", "m.room.member", state_key=USER, content={"membership": "invite"})
        )
        for age in range(50):
            await self.push(event("linkedin_123", timestamp=CREATED - (365 + age) * 86_400_000))
        fresh = event("linkedin_123", timestamp=CREATED - 500)
        await self.push(fresh)
        return fresh.event_id

    async def test_new_portal(self):
        fresh_id = await self.new_portal()
        self.assertEqual(self.post.await_count, 1)
        payload = self.post.await_args.args[1]["notification"]
        self.assertEqual(payload["event_id"], fresh_id)
        self.assertEqual(
            payload["devices"][0]["data"]["default_payload"]["mux_session"], "synthetic-session"
        )

    async def test_original_gateway_behavior(self):
        self.pusher = self.create_pusher(APP, install=False)
        await self.new_portal()
        self.assertEqual(self.post.await_count, 52)

    async def test_all_networks_and_sandbox(self):
        self.pusher = self.create_pusher(APP + ".dev")
        for network in ("linkedin", "instagram", "whatsapp"):
            self.portal(network)
            await self.push(
                event(network + "bot", "m.room.member", state_key=USER, content={"membership": "invite"})
            )
            for kind in ("m.room.message", "m.sticker", "m.reaction", "m.room.encrypted"):
                await self.push(event(network + "_123", kind, CREATED - 60_001))
        self.post.assert_not_awaited()

    async def test_real_messages_and_retries(self):
        for timestamp in (0, CREATED - 60_000, CREATED, CREATED + 86_400_000):
            await self.push(event("linkedin_123", timestamp=timestamp))
        self.assertEqual(self.post.await_count, 4)
        payload = self.post.await_args.args[1]["notification"]
        self.assertEqual(payload["counts"], {"unread": 1})
        self.assertNotIn("content", payload)
        self.assertNotIn("sender", payload)

    async def test_live_traffic_does_not_load_state(self):
        message = event("linkedin_123")
        message.internal_metadata.received_ts = CREATED + 250
        await self.push(message)
        self.api.get_room_state.assert_not_awaited()
        self.post.assert_awaited_once()

    async def test_gateway_failure_still_retries_live_message(self):
        message = event("linkedin_123")
        self.pusher.store.get_event.return_value = message
        self.post.side_effect = OSError("offline")
        action = HttpPushAction(message.event_id, ROOM, 1, ["notify"])
        with self.assertLogs("synapse.push.httppusher", level="WARNING"):
            self.assertFalse(await self.pusher._process_one(action))
        self.post.side_effect = None
        await self.push(message)
        self.assertEqual(self.post.await_count, 2)

    async def test_bot_success_only(self):
        def notice(sender, body):
            return event(sender, content={"msgtype": "m.notice", "body": body})

        success = "Private chat portal created"
        await self.push(notice("instagram_1", success))
        await self.push(notice("instagrambot", success))
        await self.push(
            notice("linkedinbot", "Successfully created portal room [Taylor](https://matrix.to/)")
        )
        self.post.assert_not_awaited()
        await self.push(notice("linkedinbot", success + "\n\nWarning: cannot encrypt"))
        await self.push(notice("linkedinbot", "Login required"))
        await self.push(notice("human", success))
        await self.push(event("linkedin_123", content={"msgtype": "m.text", "body": success}))
        self.assertEqual(self.post.await_count, 4)

    async def test_preserve_other_invites_and_rooms(self):
        invite = {"state_key": USER, "content": {"membership": "invite"}}
        await self.push(event("human", "m.room.member", **invite))
        await self.push(event("linkedinbot", "m.room.member", CREATED + 60_001, **invite))
        await self.push(
            event(
                "linkedinbot", "m.room.member", state_key="@other:local.test", content=invite["content"]
            )
        )
        await self.push(
            event("linkedinbot", "m.room.member", state_key=USER, content={"membership": "join"})
        )
        await self.push(event("instagram_123", timestamp=1))
        self.api.get_room_state.return_value.pop(("m.bridge", "linkedin"))
        await self.push(event("linkedinbot", "m.room.member", **invite))
        await self.push(event("linkedin_123", timestamp=1))
        self.portal("linkedin")
        self.api.server_name = "another.test"
        await self.push(event("linkedinbot", "m.room.member", **invite))
        await self.push(event("linkedin_123", timestamp=1))
        self.assertEqual(self.post.await_count, 9)

    async def test_state_lookup_failure_forwards(self):
        self.api.get_room_state.side_effect = RuntimeError("synthetic")
        with self.assertLogs("mux_push", level="WARNING"):
            await self.push(event("linkedin_123", timestamp=1))
        self.post.assert_awaited_once()

    async def test_unrelated_pushers_and_unsupported_versions(self):
        self.pusher = self.create_pusher("other.app")
        self.assertIs(type(self.pusher), HttpPusher)
        await self.push(event("linkedin_123", timestamp=1))
        with patch("mux_push.version", return_value="2.0"), self.assertLogs("mux_push", level="WARNING"):
            self.pusher = self.create_pusher(APP)
        self.assertIs(type(self.pusher), HttpPusher)
        await self.push(event("linkedin_123", timestamp=1))
        self.api.get_room_state.assert_not_awaited()
        self.assertEqual(self.post.await_count, 2)


if __name__ == "__main__":
    main()
