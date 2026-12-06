# 用 GitHub Actions 重编 Emerald Tablet（iOS 未签名 IPA）

这份说明对应我们这次做的东西：**在原版 emeraldtablet 工程上，把 Switch 版《法老王》汉化项目里已经验证过的
战役解析器加固补丁补进去，再用 GitHub 的 macOS 云机器编出新的未签名 IPA。**

你本地没有 Mac，所以编译走 GitHub Actions（macOS 跑一次约 10~20 分钟，公开仓库免费）。

---

## 1. 为什么必须重编

真机日志（0.2.7 b14104, ios）崩在：

```
3  akhenaten  game_load_campaign_file() + 1040
4  akhenaten  game_init(unsigned int) + 104
```

原因是 0.2.7 的 `campaign.txt` 解析器有两个老问题：

1. **用"整行里含有 `[`"判断新区段**。繁体中文原版 `campaign.txt` 是 Big5 编码，
   「加」字的字节是 `A5 5B`，第二个字节正好是 ASCII 的 `[`。
   于是任务名「羅斯加(吉薩)」「塞烏(莫塞加瓦西斯)」被当成新区段，凭空多出空战役；
   空战役让"上一个战役"的指针索引到 `steps[-1]`，把下一个战役的 `num_steps`
   覆盖成了指针值 —— 最后在战役收尾循环里越界写入，直接 signal 11。
2. 行尾固定按 `-2` 去掉 CRLF；遇到 LF 文件会吃掉每行最后一个字符，
   `get_value()` 在没有分隔符时返回 -1，指针往回走到已解析过的文本上。

我们本地 Switch 项目用的引擎（Akhenaten 0.2.9）**已经修掉了这两点**
（0.2.9 源码注释里写得很清楚："GBK/Big5 战役名会崩"），
但 iOS 这版停在 0.2.7，没吃到修复。所以思路就是：**把 0.2.9 的加固做法搬进 0.2.7，再编一次。**

好处：**原始 Big5 的 `campaign.txt` 不用再改名**，也不用为了绕 bug 去动玩家数据。

## 2. 本次新增/改动的文件

| 文件 | 作用 |
|---|---|
| `patches/akhenaten/0021-campaign-parser-hardening.patch` | 只改 `src/game/mission.cpp`：区段/任务行改为**行首锚定**、CRLF 仅在真存在时才去掉、`get_value()` 不允许回退、任务名行号与步数上限夹紧、`map_name` 下标校验 |
| `scripts/build-ios-unsigned.sh` | 无证书/无 profile 的构建脚本：同为 `build-ios-device.sh` 的配置，末尾剥签名，交给 `package-ios-ipa.sh` 出包 |
| `.github/workflows/build-unsigned-ipa.yml` | macOS 14 上自动拉取引擎 pin `38cb947…`、打补丁、编译、上传 IPA 产物 |
| `docs/BUILD_GH_ACTIONS_CN.md` | 本文件 |

补丁只碰 `mission.cpp`，和现有 0001–0020 不打架（补丁队列按文件名顺序应用）。

## 3. 把仓库传上 GitHub

三种方式任选：

**A. 网页上传（不需要装 git）**
1. 在 GitHub 新建一个空仓库（Private 也可以，Actions 免费额度同样够用）
2. 把本目录压缩包解压到本地，打开仓库页面 → **Add file → Upload files**
3. 把解压出来的**所有内容**拖进去（包括 `.github`、`patches`、`scripts`、`assets`、`platform`、`docs`、`engines` 空目录不需要）
4. Commit

> 网页上传不会保留 git 子模块信息 —— 工作流里已经做了兜底：只要 `engines/akhenaten` 没有
> `CMakeLists.txt`，就会自己 `git clone` 引擎并切到 pin `38cb947…`。

**B. 命令行（有 git 时最省事）**
```bash
git init
git add -A
git commit -m "iOS: campaign parser hardening + actions build"
git remote add origin https://github.com/<你的账号>/<仓库名>.git
git push -u origin main
```
推送用临时 PAT（用完撤销）。

## 4. 触发构建

仓库 → **Actions** → 左侧 `Build unsigned iOS IPA` → **Run workflow** → 分支选 main → Run。

也可以打 tag 触发：`git tag v0.1.1-cn && git push origin v0.1.1-cn`。

跑完（约 10~20 分钟）在该次运行页面底部 **Artifacts** 下载
`EmeraldTablet-unsigned-ipa.zip`，里面有：

- `EmeraldTablet-iOS-<sha>.ipa`（未签名，体积与官方 preview 相近，约 15~20 MB）
- `SHA256.txt`

## 5. 装到手机

IPA 是未签名的（和官方 preview 一样），必须由安装器签名：

- **ESign / Feather / Sideloadly**：用自己的 Apple ID 签（免费证书 7 天）
- **LiveContainer**：导入后在签名配置里选自己的证书再装
- **SideStore**：直接装进系统（沙盒路径正常，文件选择器也能正常授权）

> 注意：之前 dlopen 报 `missing code signature` 就是因为官方包本身无签名、
> LiveContainer 又没配证书；这次出包同样未签名，所以**必须先配好签名**再装。

## 6. 装完还要放数据

引擎仍然从 `Documents/GameData` 读游戏数据（IPA 里只有引擎自带的地图/字体/资源包）。
直接把原版 GOG 目录（含 `campaign.txt`、`Data/`、`AUDIO/`、`BINKS/`、`Maps/`）导入即可，
**这次不需要再改任务名**。

汉化仍走 `GameData/Scripts` + `GameData/Data/notosanssc-vf.ttf`（就是之前那套补丁）。
现在解析器加固了，把原始 Big5 任务名保留下来也不会崩，界面上显示的任务名会按 Big5 解码，
和中文界面混着看可能略怪；要统一成简体，后续把 53 个任务名转成 GBK/UTF-8 风格再测。

## 7. 还没验证的部分

- 这套 workflow **还没有在真实的 GitHub Actions 上跑过**（我们本机是 Windows，编不了 iOS）。
  首次触发如果报 `cmake` 版本、SDL 拉取或 `plutil` 相关错误，把日志贴回来我按报错改。
- 中文是否默认生效、字体首载是否卡顿，仍要真机确认。
- 若新包仍在别处崩溃，回传 `akhenaten-log.txt`，崩栈地址可以反查到具体函数。

> AI生成
