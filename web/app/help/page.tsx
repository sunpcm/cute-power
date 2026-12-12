import Link from "next/link";
import { ArrowUpRight } from "lucide-react";

export const metadata = { title: "使用指南" };

export default function Help() {
  return <main className="cp-wrap pub-page pub-guide">
    <h1 className="pub-h1">使用指南</h1>
    <nav className="pub-tags" aria-label="指南目录">
      <a href="#install">安装与更新</a><a href="#import">导入主题</a><a href="#try">试打</a>
      <a href="#share">发布与分享</a><Link href="/privacy">隐私</Link>
    </nav>
    <section id="install">
      <h2 className="pub-h2">安装与更新 Mac 版</h2>
      <p>支持 macOS 12 及以上系统。Apple 芯片和 Intel Mac 使用同一个通用 DMG。打开发布页，下载名称以 universal.dmg 结尾的安装包。</p>
      <p><a className="cp-btn primary" href="https://github.com/sunpcm/cute-power/releases/latest" rel="noreferrer">前往 GitHub 下载 <ArrowUpRight size={17}/></a></p>
      <p>打开 DMG，将 CutePower 拖到“应用程序”，从那里启动。更新前先从菜单栏退出 cute power，再拖入新版并选择“替换”。建议先导出重要作品。</p>
      <p>Mac 版可以离线使用，无需登录。先在应用内试打。需要在其他 App 中显示动效时，从菜单栏爪印打开辅助功能授权，按 macOS 提示允许后再试。</p>
    </section>
    <section id="import">
      <h2 className="pub-h2">把喜欢的主题带回 Mac</h2>
      <ol>
        <li>在<Link href="/explore">主题市场</Link>打开作品，确认作者、授权和文件格式，点“下载 .cutepower”。手机上可先保存文件，再传到 Mac。</li>
        <li>公开版 0.4.0 构建 10 支持 v1–v3。先在动效工作台导出一份当前作品备份，再点“导入…”选择下载的文件。工作台导入会直接替换当前作品。</li>
        <li>PNG 序列使用 v4，至少需要 0.5.0 构建 11（开发版）。这个版本也可以从菜单栏打开“我的主题”，点“导入…”加入本地库，再点“应用主题”。</li>
      </ol>
      <p>作品第几版是作者的更新次序，格式 v1–v4 决定能否导入。导入失败时先核对构建号和格式，再重新下载。请勿手动改写格式号。</p>
    </section>
    <section id="try">
      <h2 className="pub-h2">试打与连击</h2>
      <p>打开作品，在试打区输入文字，或用“普通演示”和“连击演示”直接观察动效。网页仅供预览，颜色、尺寸和节奏以 Mac 上的效果为准。</p>
      <p>在首页连续确认输入 8 次，相邻间隔不超过 2 秒，看看小猫的反应。中文组词完成后才记一次。停顿超过 2 秒可以再来一轮。在 Mac 的其他 App 内，全局动效按可识别的物理击键计数。</p>
    </section>
    <section id="share">
      <h2 className="pub-h2">收藏、保存与分享</h2>
      <p>登录后可收藏公开主题，或把指定版本保存为个人云端副本。收藏跟随原作，副本独立占用空间，不能再次分享或发布。网页保存不会改变 Mac 本地主题。</p>
      <p>从 Mac 动效工作台导出自己有权发布的文件，再到<Link href="/studio/upload">创作中心上传</Link>。单文件最多 32 MiB，每个账号 500 MiB，单个主题最多 20 个版本。回收站保留 30 天，彻底删除前仍占空间。</p>
      <p>私有作品仅自己管理。创建分享链接后，持有链接或二维码的人都能访问指定版本。可以在创作中心撤销链接，已下载或保存的副本无法收回。选择公开发布需等待审核，修改后需要重新审核。</p>
      <p>发现侵权或不当内容，请登录后在作品详情或分享页点击“举报”，填写原因并提交。</p>
    </section>
  </main>;
}
