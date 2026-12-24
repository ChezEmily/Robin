# Robin 皮肤包 · Robin skin packs

## 使用与移除

皮肤只改变外观。普通版的便签、周历和日历功能都能直接用。

1. 下载一个 `.robinskin` 文件。想过圣诞节，选 `Christmas.robinskin` 就好。
2. 右击便签，选 **皮肤… → 导入皮肤…**，打开刚下载的文件。
3. 导入后立即生效。在 **已安装** 里可以换一款。

**想暂时关掉？** 关掉顶部开关就好。下次打开，每款皮肤还记得自己的雪量、声音开关和音乐选择。

**想移除或换版本？** 选中旧版，点 **移除皮肤…** 并确认，再导入新版。这样会清除旧版设置，保留下载文件、音乐和日程。

知更在本机检查并复制皮肤包。导入时不联网、不执行脚本，也不需要日历权限。

安装副本在 `~/Library/Application Support/RobinDesktop/Skins/`。若选中的皮肤损坏，启动时会恢复普通外观。

## Install and remove

Skins are optional. Robin’s notes, week view and calendars all work without them.

1. Download a `.robinskin` file. For the Christmas skin, just get `Christmas.robinskin`.
2. Right-click your note and choose **Skins… → Import Skin…**. Open the file you downloaded.
3. The skin appears right away. Switch skins under **Installed**.

**Taking a break?** Turn off the switch at the top. Robin remembers each skin’s snowfall, sound and music choices.

**Removing or updating a skin?** Select it, click **Remove Skin…** and confirm. Then import the new version. Removal clears that skin’s settings but keeps your download, music and plans.

Robin checks and copies the file locally. Importing runs no scripts and requires no network or calendar access.

Copies live in `~/Library/Application Support/RobinDesktop/Skins/`. Robin uses the default look if the selected skin can’t load at startup.

## 自制皮肤 · Authoring a v1 pack

只想使用皮肤？读到这里就够了。下面是给制作者的文件格式。

- 便签和设置窗口显示 6 枚贴纸，周历显示 9 枚。位置名称固定，图案和双语标签可以自己设计。
- 建议从单图模式开始，不用重新编译知更。皮肤不能执行代码，也不能改变日历、数据或操作逻辑。
- 要改圣诞图稿，另下 `Robin-Christmas-1.0.0-Source.zip`，解压后看 `Skins/Christmas/README.md`。分发时请附上许可和署名。

The rest of this file is for skin creators.

- Notes and settings use six sticker positions. Week uses all nine. The IDs are fixed, but you can choose any artwork and bilingual labels.
- Start with single images. No need to rebuild Robin. Packs can’t run code or change calendars, data or app behavior.
- To edit the Christmas artwork, extract `Robin-Christmas-1.0.0-Source.zip` and read `Skins/Christmas/README.md`. Include licensing and credits with your work.

| 字段 / Field | 规则 / Rule |
| --- | --- |
| Container | Binary plist `bplist00`, ≤ 4 MiB, ≤ 128 plist objects. Exactly the ten keys below. |
| `format` | Integer `1` |
| `id` | Unique stable ASCII identifier matching `[a-z][a-z0-9-]{0,47}` |
| `version` | Three dot-separated groups of 1–4 ASCII digits, e.g. `1.0.0` |
| `nameZH`, `nameEN` | 中文名、英文名 / Chinese and English names |
| `labelsZH`, `labelsEN` | One dictionary per language mapping each of the nine slot IDs to a label |
| `images` | Dictionary of image IDs to embedded PNG data, without filenames or URLs |
| `layered` | Boolean. `false` for nine single images with a shared bounce. `true` for the 15-layer layout, lights and preset animations. |
| `snowfall` | Boolean. Allows the user to enable snow independently of the image layout. |

名称与标签各限 1 至 64 个 Unicode 标量，不含首尾空白、控制符、换行或 `://`。为便于阅读，请尽量使用短名称。

每张图不超过 1 MiB，宽高均为 16 至 512 像素。使用单帧、非交错、每通道 8 位的 RGBA PNG。只允许 IHDR、IDAT、IEND 及可选的 sRGB、gAMA、cHRM 块。

Names and labels must contain 1–64 Unicode scalars, with no surrounding whitespace, controls, line breaks or `://`. Short names fit best.

Each image must be ≤ 1 MiB, with each edge between 16 and 512 pixels. Use single-frame, non-interlaced, 8-bit RGBA PNGs.

Only IHDR, IDAT, IEND and optional sRGB, gAMA and cHRM chunks are accepted.

### 单图示例 · Single-image example

准备九张符合上述要求的同名 PNG，运行下面的 Python 3 示例。示例选择花朵主题，槽位顺序与音乐面板一致。将生成的文件导入 Robin 即可预览。

Place nine matching PNGs in the current directory and run this Python 3 example. This flower theme uses the music panel’s slot order. Import the resulting file to preview it.

```python
from pathlib import Path
import plistlib

slots = "cat stocking robin bell tree gift ginger snowman mug".split()
pack = dict(
    format=1, id="garden-demo", version="1.0.0",
    nameZH="小花园", nameEN="Garden", layered=False, snowfall=False,
    labelsZH=dict(zip(slots, "雏菊 玫瑰 鸢尾 风铃草 百合 紫罗兰 郁金香 樱花 木槿".split())),
    labelsEN=dict(zip(slots, "Daisy Rose Iris Bluebell Lily Violet Tulip Cherry Hibiscus".split())),
    images={slot: Path(slot + ".png").read_bytes() for slot in slots},
)
Path("Garden.robinskin").write_bytes(plistlib.dumps(pack, fmt=plistlib.FMT_BINARY))
```

### 分层模式 · Layered layout

分层模式仍使用九组标签。将 `cat` 图替换为下表中的六张同尺寸图，并给 `gift` 添加 `lid` 层。各图的像素尺寸必须与预设动画一致。

Keep all nine labels. Replace the `cat` image with six aligned layers and add a separate `lid` for `gift`. The animation preset requires the following exact pixel dimensions.

| 图层 / Layer | px |
| --- | --- |
| `cat-seat`, `cat-head`, `cat-grand`, `cat-far`, `cat-near`, `cat-notes` | 464 × 360 |
| `stocking` | 168 × 192 |
| `robin` | 196 × 204 |
| `bell` | 164 × 158 |
| `tree` | 180 × 224 |
| `gift`, `lid` | 172 × 164 |
| `ginger` | 172 × 190 |
| `snowman` | 192 × 214 |
| `mug` | 184 × 188 |
