import { first, type Query } from "@/components/catalog";
import { Details } from "@/components/Details";

export const metadata = { title: "主题详情" };

export default async function ThemePage({ params, searchParams }: {
  params: Promise<{ id: string }>; searchParams: Promise<Query>;
}) {
  const { id } = await params;
  const version = first((await searchParams).version);
  return <Details key={id + ":" + (version ?? "latest")} id={id} version={version}/>;
}
