import { headers } from "next/headers";
import { first, safeNext, type Query } from "@/components/catalog";
import Login from "@/components/Login";
import { localInboxUrl } from "./mailpit";

export const metadata = { title: "邮箱登录", robots: { index: false, follow: false } };

export default async function LoginPage({ searchParams }: { searchParams: Promise<Query> }) {
  const next = safeNext(first((await searchParams).next));
  const inboxUrl = localInboxUrl(process.env.APP_ORIGIN, process.env.SMTP_HOST,
    process.env.MAILPIT_PORT, (await headers()).get("host"));
  return <main className="cp-wrap pub-page"><Login next={next} inboxUrl={inboxUrl}/></main>;
}
