import Link from "next/link";

export default function Missing() {
  return <main className="cp-wrap pub-state">
    <h1 className="pub-h2">找不到这个页面</h1>
    <Link className="cp-btn" href="/explore">回到主题市场</Link>
  </main>;
}
