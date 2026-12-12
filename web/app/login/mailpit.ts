function validPort(value: string | undefined): value is string {
  return !!value && /^[1-9][0-9]{0,4}$/.test(value) && Number(value) <= 65535;
}

export function localInboxUrl(
  origin: string | undefined,
  smtpHost: string | undefined,
  inboxPort: string | undefined,
  requestHost: string | null,
): string | null {
  const port = /^http:\/\/127\.0\.0\.1:([0-9]+)$/.exec(origin ?? "")?.[1];
  if (!validPort(port) || !validPort(inboxPort)) return null;
  if (smtpHost !== "mailpit" && smtpHost !== "127.0.0.1") return null;
  // Match the current request, including custom ports. Browsers omit port 80.
  if (requestHost !== "127.0.0.1:" + port && !(port === "80" && requestHost === "127.0.0.1")) return null;
  return "http://127.0.0.1:" + inboxPort + "/";
}

export function isLocalPage(origin: string) {
  return origin === "http://127.0.0.1" ||
    validPort(/^http:\/\/127\.0\.0\.1:([0-9]+)$/.exec(origin)?.[1]);
}
