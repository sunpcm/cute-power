"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useId, useState, useSyncExternalStore } from "react";
import { ChevronDown, ChevronLeft, ChevronRight, Download, Heart, Search, BadgeCheck } from "lucide-react";
import ThemePlayer from "@/renderer/ThemePlayer";
import { Byline, Avatar, State, useResource } from "./data";
import { fileUrl, listingUrl, marketTags, type Author, type Listing, type filters } from "./catalog";

function Grid({ items }: Pick<Listing, "items">) {
  return <div className="pub-grid">
    {items.map(item => <article className="pub-piece" key={item.id}>
      <Link className="pub-preview" href={"/themes/" + encodeURIComponent(item.id)}>
        <div className="pub-cover">
          <ThemePlayer mode="card" title={item.title} src={fileUrl(item.id, item.current)} />
          {item.featured && <span className="pub-pick-label">精选</span>}
        </div>
        <h3>{item.title}{item.official && <BadgeCheck aria-label="官方主题" size={18}/>}</h3>
      </Link>
      <div className="pub-between">
        <Byline author={item.owner} />
        <span className="pub-stats">
          <Heart size={14} aria-label="收藏" fill={item.favorited ? "currentColor" : "none"}/>{item.favorites}
          <Download size={14} aria-label="下载"/>{item.downloads}
        </span>
      </div>
    </article>)}
  </div>;
}

export function Picks() {
  const { data, error, retry } = useResource<Listing>("/api/themes?sort=featured&limit=3");
  if (!data) return <State error={error} retry={retry}/>;
  return data.items.length ? <Grid items={data.items}/> : <State title="还没有公开作品"/>;
}

export function AuthorPage({ id, page }: { id: string; page: number }) {
  const { data, error, retry } = useResource<{ user: Author }>("/api/users/" + encodeURIComponent(id));
  if (!data) return <State error={error} retry={retry}/>;
  return <>
    <section className="pub-person">
      <Avatar author={data.user}/>
      <div>
        <h1 className="pub-h1">{data.user.name}</h1>
        {data.user.bio && <p>{data.user.bio}</p>}
      </div>
    </section>
    <h2 className="pub-h2">公开作品</h2>
    <Gallery owner={id} selection={{ page, q: "", tag: "", sort: "new" }}/>
  </>;
}

type Selection = ReturnType<typeof filters>;

const narrowScreen = () => window.matchMedia("(max-width: 840px)");
function subscribeWidth(update: () => void) {
  const screen = narrowScreen();
  screen.addEventListener("change", update);
  return () => screen.removeEventListener("change", update);
}

function MarketTags({ tags, selected, href }: {
  tags: string[]; selected: string; href: (tag: string) => string;
}) {
  const narrow = useSyncExternalStore(subscribeWidth, () => narrowScreen().matches, () => true);
  const [expanded, setExpanded] = useState(false);
  const id = useId();
  const { visible, more } = marketTags(tags, selected, narrow);
  const link = (tag: string) => <Link key={tag} href={href(tag)} title={tag || "全部"}
    aria-current={selected === tag ? "true" : undefined}>{tag || "全部"}</Link>;

  return <nav className="pub-tags pub-market-tags" aria-label="按标签筛选" data-compact={!expanded && more.length > 0}>
    {link("")}
    {visible.map(link)}
    {more.length > 0 && <>
      <button type="button" aria-expanded={expanded} aria-controls={id} onClick={() => setExpanded(!expanded)}>
        {expanded ? "收起" : "更多标签"}<ChevronDown size={14} aria-hidden/>
      </button>
      <div id={id} hidden={!expanded}>{expanded && more.map(link)}</div>
    </>}
  </nav>;
}

export function Gallery({ selection, owner }: { selection: Selection; owner?: string }) {
  const { q, page, sort, tag } = selection;
  const router = useRouter();
  const { data, error, retry } = useResource<Listing>(listingUrl("/api/themes",
    { ...selection, owner: owner || "", limit: 12 }));
  const url = (changes: Partial<Selection>) => owner ?
    listingUrl("/users/" + encodeURIComponent(owner), { page: changes.page || 1 }) :
    listingUrl("/explore", { ...selection, page: 1, ...changes });
  const pages = Math.ceil((data?.total ?? 0) / 12);
  return <>
    {!owner && <>
      <div className="pub-tools">
        <form key={q} role="search" className="pub-search" onSubmit={event => {
          event.preventDefault();
          router.push(url({ q: String(new FormData(event.currentTarget).get("q")).trim() }));
        }}>
          <Search aria-hidden size={19}/>
          <input name="q" type="search" aria-label="搜索主题" placeholder="搜索主题" defaultValue={q} maxLength={100}/>
          <button type="submit">搜索</button>
        </form>
        <select aria-label="排序" className="cp-field" value={sort} onChange={event => router.push(url({ sort: event.target.value }))}>
          <option value="featured">精选优先</option>
          <option value="new">最新发布</option>
          <option value="popular">最受欢迎</option>
        </select>
      </div>
      <MarketTags key={tag} tags={data?.tags ?? []} selected={tag} href={t => url({ tag: t })}/>
    </>}
    {!data ? <State error={error} retry={retry}/> :
      data.items.length ? <>
        <p className="pub-total" role="status">共 {data.total} 个主题</p>
        <Grid items={data.items}/>
        {pages > 1 && <nav className="pub-pages" aria-label="分页">
          {page > 1 && <Link className="cp-btn" href={url({ page: page - 1 })}><ChevronLeft size={16}/>上一页</Link>}
          <span>{page} / {pages}</span>
          {page < pages && <Link className="cp-btn" href={url({ page: page + 1 })}>下一页<ChevronRight size={16}/></Link>}
        </nav>}
      </> :
        <div className="pub-state">
          <p>{page > 1 ? "这一页没有作品" : owner ? "这位作者还没有公开作品" : "没有找到匹配的主题"}</p>
          <Link className="cp-btn" href={page > 1 ? url({ page: 1 }) : "/explore"}>{page > 1 ? "回到第一页" : "查看全部主题"}</Link>
        </div>}
  </>;
}
