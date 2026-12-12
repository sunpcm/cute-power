import { Details } from "@/components/Details";

export const metadata = { title: "分享试打", robots: { index: false, follow: false } };

export default async function Shared({ params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  return <Details key={token} share={token}/>;
}
