import type { Metadata } from "next";
import Link from "next/link";
import { Header, Session } from "@/components/Header";
import "./globals.css";
import "./public.css";

export const metadata: Metadata = {
  title: { default: "cute power · Mac 打字动效主题中心", template: "%s · cute power" },
  description: "为 Mac 的每次输入添一点可爱。试打、下载或分享你的 .cutepower 动效主题。",
  referrer: "no-referrer",
};

export default function Layout({ children }: { children: React.ReactNode }) {
  return <html lang="zh-CN"><body>
    <a className="pub-skip" href="#content">跳到内容</a>
    <Session>
      <Header />
      <div id="content" tabIndex={-1}>{children}</div>
    </Session>
    <footer className="cp-wrap pub-foot">
      <span>cute power <small>© sunpcm</small></span>
      <nav aria-label="页脚">
        <Link href="/help">安装与更新</Link>
        <Link href="/privacy">隐私说明</Link>
        <a href="https://github.com/sunpcm/cute-power" rel="noreferrer">GitHub ↗</a>
      </nav>
    </footer>
  </body></html>;
}
