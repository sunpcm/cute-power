import Link from "next/link";
import { ArrowRight, Download, LockKeyhole } from "lucide-react";
import CatDesk from "@/components/CatDesk";
import { Picks } from "@/components/Gallery";

export default function Home() {
  return <main className="cp-wrap">
    <section className="pub-hero">
      <div className="hero-copy">
        <p className="pub-kicker"><span className="hero-key">⌘</span> macOS 打字动效</p>
        <h1>敲敲键盘，<br/><em>小猫探头</em>。</h1>
        <p className="hero-note">给光标添一枚爪印，连击 8 次唤出小黑猫。<br/>在这里试打，带喜欢的动效回 Mac。</p>
        <div className="pub-row">
          <Link className="cp-btn primary" href="/explore">逛主题市场 <ArrowRight size={18}/></Link>
          <Link className="cp-btn" href="/help#install"><Download size={17}/>下载 Mac 版</Link>
        </div>
      </div>
      <div>
        <CatDesk/>
        <p className="hero-hint"><LockKeyhole size={13}/> 试打内容只留在此页 · 连续输入，间隔不超过 2 秒</p>
      </div>
    </section>
    <section className="pub-picks">
      <div className="pub-between">
        <h2 className="pub-h2">主题橱窗</h2>
        <Link className="pub-link" href="/explore">查看全部 <ArrowRight size={17}/></Link>
      </div>
      <Picks/>
    </section>
    <section className="pub-banner">
      <div><h2 className="pub-h2">让你的作品也动起来</h2>
        <p>在 Mac 动效工作台导出 .cutepower 文件，上传后就能分享试打链接。</p></div>
      <Link href="/studio/upload" className="cp-btn">上传主题 <ArrowRight size={17}/></Link>
    </section>
  </main>;
}
