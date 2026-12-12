import { filters, type Query } from "@/components/catalog";
import { AuthorPage } from "@/components/Gallery";

export const metadata = { title: "作者主页" };

export default async function Profile({ params, searchParams }: {
  params: Promise<{ id: string }>; searchParams: Promise<Query>;
}) {
  return <main className="cp-wrap pub-page">
    <AuthorPage id={(await params).id} page={filters(await searchParams).page} />
  </main>;
}
