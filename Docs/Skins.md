# Robin 皮肤包 · Robin skin packs

## 使用与移除

普通版自带完整的便签、周历、分栏、背景和日历设置。无需下载皮肤。要试用皮肤，请单独取得一个 `.robinskin` 文件，在菜单栏或便签右键菜单中选择 **皮肤… → 导入皮肤…**。导入只复制通过校验的文件，不联网、运行脚本或申请日历权限。

- 在 **已安装** 中选择皮肤会立即启用。关闭顶部开关可恢复普通外观，再次开启会沿用原设置。音频选择、声音开关和雪量按皮肤分别保存。
- 选择 **移除皮肤…** 并确认后，会恢复普通外观，删除该皮肤的安装副本与偏好。下载的原包、本机音乐和日程均保留。相同 ID 的皮肤不能直接覆盖，替换前需先移除旧版。
- 1.0.0 源码版把副本保存在 `~/Library/Application Support/RobinDesktop/Skins/`。启动时会忽略损坏的文件。如果上次选用的皮肤不可用，会使用普通外观。
- 圣诞包可单独使用 `Robin-Christmas-1.0.0-Source.zip` 构建，在解压后的 `Robin-Christmas` 文件夹中运行 `./Skins/Christmas/build.sh "$PWD/Build/Christmas.robinskin"`。普通版源码独立构建，无需此目录。皮肤的分发授权和署名需随各自的作品提供。

## Install and remove

The default appearance includes notes, week view, column settings, backgrounds and calendar options. Skins are optional. Obtain a separate `.robinskin` file and choose **Skins… → Import Skin…** from the menu bar or the note’s shortcut menu. Robin validates and copies the file locally. Importing a skin runs no scripts and requests no network or calendar access.

- Choosing a skin under **Installed** activates it. Turn off the top switch for the default appearance. Each skin retains its own audio assignments, sound preference and snowfall level.
- **Remove Skin…** clears the installed copy and its preferences after confirmation and returns to the default appearance. Downloads, local audio files and events stay intact. To replace an existing ID, remove the old version first.
- The 1.0.0 source build stores copies under `~/Library/Application Support/RobinDesktop/Skins/`. Robin skips invalid files at launch and falls back to its default appearance when the selected pack is unavailable.
- To build the optional Christmas pack, extract `Robin-Christmas-1.0.0-Source.zip` and run `./Skins/Christmas/build.sh "$PWD/Build/Christmas.robinskin"` in the extracted `Robin-Christmas` folder. The standard app builds independently. Include license and attribution information for each skin you distribute.

## 自制皮肤 · Authoring a v1 pack

第一版把皮肤限定为窗口边缘的九个贴纸位、对应的双语名称和动态效果选项。槽位名只标识位置，可以放任意主题的图案。便签和设置窗使用其中六个，周历使用全部九个。自制皮肤建议先用单图模式，无需重新编译 Robin。主题不能执行代码，也不能改变日历、数据或操作逻辑。

Version 1 supports nine positions around the window, bilingual labels and animation options. Slot IDs refer to positions. Any theme can supply new art. Notes and settings use six slots, while Week uses all nine. Start with the single-image layout to make a new skin without recompiling Robin. Packs cannot execute code, change calendars or redefine app behavior.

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

名称与标签各限 1 至 64 个 Unicode 标量，不含首尾空白、控制符、换行或 `://`。为便于阅读，请尽量使用短名称。每张图不超过 1 MiB，宽高均为 16 至 512 像素。使用单帧、非交错、每通道 8 位的 RGBA PNG。只允许 IHDR、IDAT、IEND 及可选的 sRGB、gAMA、cHRM 块。

Names and labels must contain 1–64 Unicode scalars, with no surrounding whitespace, controls, line breaks or `://`. Short names fit best. Each image must be ≤ 1 MiB, with each edge between 16 and 512 pixels. Use single-frame, non-interlaced, 8-bit RGBA PNGs. Only IHDR, IDAT, IEND and optional sRGB, gAMA and cHRM chunks are accepted.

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
