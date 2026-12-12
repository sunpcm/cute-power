"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { Cat, Flower2, Moon, PawPrint, Star, Sun } from "lucide-react";
import { api, ClientError } from "@/lib/client";
import type { Author } from "./catalog";

export function message(error: unknown) {
  return error instanceof Error ? error.message : "操作未完成，请重试";
}

export function useResource<T>(path: string) {
  const [result, setResult] = useState<{ path: string; data?: T; error?: string; status?: number }>();
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    const abort = new AbortController();
    api<T>(path, { signal: abort.signal }).then(data => {
      if (!abort.signal.aborted) setResult({ path, data });
    }).catch(error => {
      if (!abort.signal.aborted) setResult({ path, error: message(error),
        status: error instanceof ClientError ? error.status : undefined });
    });
    return () => abort.abort();
  }, [path, attempt]);
  return {
    ...(result?.path === path ? result : {}),
    retry() { setResult(undefined); setAttempt(a => a + 1); },
  };
}

export function State({ error, retry, title }: { error?: string; retry?: () => void; title?: string }) {
  return <div className="pub-state" role={error ? "alert" : "status"}>
    <PawPrint size={27} aria-hidden />
    <strong>{title || (error ? "加载失败" : "正在加载…")}</strong>
    {error && <p>{error}</p>}
    {error && retry && <button type="button" className="cp-btn" onClick={retry}>重新加载</button>}
  </div>;
}

export function Avatar({ author }: { author: Author }) {
  const icons = { paw: PawPrint, cat: Cat, moon: Moon, star: Star, flower: Flower2, sun: Sun };
  const Icon = Object.hasOwn(icons, author.avatar) ? icons[author.avatar as keyof typeof icons] : PawPrint;
  return <span className="pub-avatar"><Icon size="1.15em" aria-hidden /></span>;
}

export function Byline({ author }: { author: Author }) {
  return <Link className="pub-by" href={"/users/" + encodeURIComponent(author.id)}>
    <Avatar author={author} /><span>{author.name}</span>
  </Link>;
}
