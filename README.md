# LeafFiles 产品官网

[访问官网](https://leaffiles.github.io/LeafFiles/) · [终端安装](https://leaffiles.github.io/LeafFiles/#quick-install) · [应用源码](https://github.com/LeafFiles/LeafFiles/tree/main)

LeafFiles（原 WinFile）是源码可查看、官方 App 可免费办公的原生 macOS 文件管理器，提供空间清理、微信附件整理、MTP 安卓文件管理、多格式解压、多页签与个人收藏。官网当前介绍 v3.0.5（构建 50）的文件工具栏和系统分享，也补充了 3.0.4 的分屏恢复说明。感谢 @gongPing123456 和 @YGAS 的建议。

近期修复已完成回归验证，当前本机使用中暂未发现明显问题。后续围绕文件浏览、整理和管理持续打磨，以界面优化、性能提升和问题修复为主，不扩展无关功能。中英文官网同步更新维护方向，保留原终端安装命令与应用内更新渠道。新增独立贡献者致谢区，根据公开 Issue 感谢 @KaKi87 的建议、问题反馈与验证，也感谢 @tpxxn 在 Issue #11 提出的分屏、磁盘映像和访达集成建议。

v2.2.1 修复当前目录拖入子文件夹时意外产生副本的问题，其他目录拖入仍为复制。

中英文页面共用绿色视觉与安装入口，右上角可切换语言。首页与分屏图取自 3.0.0 正式构建，使用隔离的示例目录。侧栏插入线截取自 3.0 的排序验收画面。空间清理截图仍按实际版本标注 v1.3.0，MTP 截图使用真实设备上的生成样例。

官网顶部提供终端安装命令。已有用户可在 LeafFiles 菜单中选择「检查更新…」，也可从 v3.0.5 的 GitHub Release 查找通用版 ZIP。原一键安装命令、GitHub 地址与自动更新渠道保持不变，已有收藏与设置继续沿用。从 v2.0.1 起，安装目录为 LeafFiles.app，curl 脚本备份并迁移旧目录；应用内更新可能保留原目录名。部分历史截图仍使用 WinFile 名称。

```bash
curl -fsSL https://raw.githubusercontent.com/LeafFiles/LeafFiles/main/install.sh | /bin/bash
```
