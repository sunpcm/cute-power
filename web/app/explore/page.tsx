import { filters, type Query } from "@/components/catalog";
import { Gallery } from "@/components/Gallery";

export const metadata = { title: "主题市场" };

export default async function Explore({ searchParams }: { searchParams: Promise<Query> }) {
  return <main className="cp-wrap pub-page">
    <h1 className="pub-h1">主题市场</h1>
    <Gallery selection={filters(await searchParams)} />
  </main>;
}
