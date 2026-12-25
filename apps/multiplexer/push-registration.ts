export type PushState = { registered: boolean; retry: boolean };
export type PushNative = { available: boolean; later(request: { op: string }): Promise<unknown> };

export async function updatePush(user: string, permission: string, enabled: boolean, desktop: boolean,
                                 visibility: string, native?: PushNative | null): Promise<PushState> {
  if (!user || desktop || !native?.available) return { registered: false, retry: false };
  // an unknown permission is not a revocation. keep a working server registration.
  if (enabled && permission === 'unknown') return { registered: false, retry: true };
  const register = enabled && permission === 'granted';
  if (register && visibility !== 'visible') return { registered: false, retry: true };
  try {
    const result = await native.later({ op: register ? 'registerPush' : 'unregisterPush' }) as { registered?: boolean };
    return { registered: register && result.registered === true, retry: register && result.registered !== true };
  } catch {
    // both token acquisition and server requests can fail offline. the view retries.
    return { registered: false, retry: true };
  }
}
