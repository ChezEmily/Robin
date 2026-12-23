#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Double-click in Finder, or run with --check or --no-reveal in Terminal.
set -uo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
unset CDPATH BASH_ENV ENV DEVELOPER_DIR TOOLCHAINS SDKROOT

say() {
    case "${LC_ALL:-${LC_MESSAGES:-${LANG:-en}}}" in
        zh*|ZH*) printf '%s\n' "$1" ;;
        *) printf '%s\n' "$2" ;;
    esac
}

finish() {
    if [[ -z "$mode" && -t 0 && -t 1 ]]; then
        say '按回车键结束。' 'Press Return to finish.'
        IFS= read -r _ || :
    fi
    exit "$1"
}

stop() {
    say "$1" "$2"
    finish 1
}

bad_source() {
    stop '源码不完整、脚本版本不匹配或文件缺少权限。请核对下载来源，用访达重新解压整个源码包，再双击其中的 Build Robin.command。' \
         'Files are missing, mismatched or inaccessible. Verify the download source, extract the entire ZIP again in Finder and double-click Build Robin.command inside it.'
}

bad_manifest() {
    stop '找不到完整有效的源码清单。请核对来源，用访达把整个 ZIP 解压到新文件夹，再双击其中的 Build Robin.command。' \
         'The source file list is missing or invalid. Verify the source, extract the entire ZIP into a new folder in Finder and double-click Build Robin.command there.'
}

check_required_sources() {
    local list=Tools/PublicFiles.txt file main_listed=0
    [[ ! -L "$list" && -f "$list" && -r "$list" && -s "$list" ]] || bad_manifest
    # A glob alone misses files lost during extraction. Check only direct
    # Sources entries here and leave additional local Swift files to the glob.
    while IFS= read -r file || [[ -n "$file" ]]; do
        case "/$file/" in *'/../'*|*'/./'*|*'//'*|*'\'*) bad_manifest ;; esac
        [[ "$file" == Sources/* ]] || continue
        [[ "$file" =~ ^Sources/[A-Za-z0-9_]+[.]swift$ ]] || bad_manifest
        [[ ! -L "$file" && -f "$file" && -r "$file" && -s "$file" ]] ||
            stop "无法使用 ${file}。文件可能缺失、为空或无法读取。请用访达把整个 ZIP 解压到新文件夹，再双击其中的 Build Robin.command。" \
                 "Robin can’t use ${file}. It may be missing, empty or unreadable. Extract the entire ZIP into a new folder in Finder and double-click Build Robin.command there."
        if [[ "$file" == Sources/Main.swift ]]; then main_listed=1; fi
    done < "$list" || bad_manifest
    [[ "$main_listed" == 1 ]] || bad_manifest
}

missing_tools() {
    say '未找到 Apple 命令行工具。请在「终端」中手动运行下方命令。' \
        'Apple Command Line Tools were not found. Run this command in Terminal yourself.'
    printf '\n    xcode-select --install\n\n'
    say '按 Apple 的提示完成安装，再双击 Build Robin.command。' \
        'Follow Apple’s installer, then double-click Build Robin.command again.'
    finish 1
}

update_tools() {
    stop '需要 Apple Swift 和 macOS 14 或更高版本的 SDK。请在「软件更新」中更新命令行工具。若使用 Xcode，请打开它完成设置，再双击 Build Robin.command。' \
         'Apple Swift and the macOS 14 SDK or later are required. Update Command Line Tools in Software Update. If using Xcode, open it to finish setup. Then double-click Build Robin.command again.'
}

is_robin_info() {
    [[ -f "$1" && ! -L "$1" &&
       "$(plutil -extract CFBundleIdentifier raw "$1" 2>/dev/null)" == local.chezemily.robin &&
       "$(plutil -extract CFBundleExecutable raw "$1" 2>/dev/null)" == RobinDesktop ]]
}

is_robin() {
    local contents="$1/Contents"
    [[ -d "$1" && ! -L "$1" && ! -L "$contents" && ! -L "$contents/MacOS" &&
       -f "$contents/MacOS/RobinDesktop" && -x "$contents/MacOS/RobinDesktop" &&
       ! -L "$contents/MacOS/RobinDesktop" ]] && is_robin_info "$contents/Info.plist"
}

mode="${1:-}"
if (( $# > 1 )) || [[ $# == 1 && "$mode" != --check && "$mode" != --no-reveal ]]; then
    say '用法：./"Build Robin.command" [--check 或 --no-reveal]' \
        'Usage: ./"Build Robin.command" [--check | --no-reveal]'
    exit 2
fi

say '知更 · Robin    本机编译，无需加入 Apple 开发者计划。' \
    'Robin    Local build. No Apple Developer Program membership needed.'
say '[1/3] 检查 Mac 和 Apple 编译工具…' '[1/3] Checking your Mac and Apple tools…'
system="$(sw_vers -productVersion 2>/dev/null)" || system=''
if [[ ! "$system" =~ ^[0-9]+\. ]] || (( ${system%%.*} < 14 )) ||
   [[ "$(uname -m)" != arm64 && "$(sysctl -n hw.optional.arm64 2>/dev/null)" != 1 ]]; then
    stop '需要搭载 Apple 芯片且运行 macOS 14 或更高版本的 Mac。' \
         'This build requires a Mac with Apple silicon running macOS 14 or later.'
fi

# Check the selected installation before invoking any developer-tool shims.
dev="$(xcode-select -p 2>/dev/null)" || missing_tools
[[ -d "$dev" && ( -x "$dev/usr/bin/swiftc" || -x "$dev/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc" ) ]] || missing_tools
export DEVELOPER_DIR="$dev"
compiler="$(xcrun --no-cache --sdk macosx --find swiftc 2>/dev/null)" || update_tools
swift="$("$compiler" --version 2>/dev/null)" || update_tools
sdk="$(xcrun --no-cache --sdk macosx --show-sdk-path 2>/dev/null)" || update_tools
version="$(xcrun --no-cache --sdk macosx --show-sdk-version 2>/dev/null)" || update_tools
[[ "$swift" == *'Apple Swift version '* && -d "$sdk/System/Library/Frameworks/AppKit.framework" &&
   "$version" =~ ^[0-9]+\. ]] && (( ${version%%.*} >= 14 )) || update_tools

say '[2/3] 检查源码和输出目录…' '[2/3] Checking source files and the output folder…'
[[ ! -L "$0" ]] && cd -P -- "$(dirname -- "$0")" 2>/dev/null || bad_source
for dir in Sources Resources Resources/{zh-Hans,en}.lproj Tools Tools/ReleaseArt; do
    [[ ! -L "$dir" && -d "$dir" && -r "$dir" && -x "$dir" ]] || bad_source
done
check_required_sources
for file in LICENSE NOTICE.md BRAND.md Resources/chez-emily-product.png Sources/Main.swift Sources/*.swift \
            Resources/RobinDesktop.entitlements Resources/{zh-Hans,en}.lproj/InfoPlist.strings \
            Tools/ReleaseArt/{Backgrounds,Brand,Drawing,main}.swift; do
    [[ ! -L "$file" && -f "$file" && -r "$file" ]] || bad_source
done
is_robin_info Resources/Info.plist || bad_source
for script in build.sh Tools/render-art.sh; do
    [[ -f "$script" && ! -L "$script" && -x "$script" && -r "$script" ]] || bad_source
    /bin/bash -n "$script" 2>/dev/null || bad_source
done

app="$PWD/Build/Robin Desktop.app"
if [[ -L Build || ( -e Build && ( ! -d Build || ! -w Build || ! -x Build ) ) || ( ! -e Build && ! -w . ) ]]; then
    stop '无法安全写入 Build 文件夹。请将完整源码解压到自己可写的新文件夹再试。' \
         'Cannot safely write to Build. Extract the entire ZIP into a new folder you can write to and try again.'
fi
if [[ -e "$app" || -L "$app" ]]; then
    is_robin "$app" || stop 'Build/Robin Desktop.app 已被其他内容占用，未覆盖。请换一个新文件夹解压。' \
                            'Something else occupies Build/Robin Desktop.app. It was left untouched. Extract the ZIP into a new folder.'
    say '重新编译会替换此文件夹内已有的 Build/Robin Desktop.app。' \
        'Rebuilding replaces the existing Build/Robin Desktop.app in this folder.'
fi
if [[ "$mode" == --check ]]; then
    say '[3/3] 预检通过。未编译或打开任何应用。' '[3/3] Checks passed. No app was built or opened.'
    exit 0
fi

say '[3/3] 正在绘制图标、编译并验证本地签名。可能需要几分钟，请保持窗口打开。' \
    '[3/3] Drawing artwork, compiling and verifying the local signature. Keep this window open. This may take a few minutes.'
if ! summary="$(./build.sh 2>&1 | tail -n 8 | cut -c 1-200)"; then
    say '编译失败。以下为最后几行提示。' 'The build failed. Here are the last few messages.'
    printf '%s\n' "$summary"
    stop '请检查可用磁盘空间和命令行工具更新后重试。开发者可在源码目录运行 ./build.sh 查看完整信息。' \
         'Check free disk space and Command Line Tools updates, then try again. Developers can run ./build.sh in the source folder for full details.'
fi
is_robin "$app" || stop '无法确认编译产物，请核对源码包后再试。' \
                       'Could not verify the built app. Check the source ZIP and try again.'
say '编译完成。应用尚未安装或启动。' 'Build complete. The app was neither installed nor launched.'
printf '    %s\n' "$app"
if [[ "$mode" != --no-reveal ]] && ! open -R "$app" >/dev/null 2>&1; then
    say '请手动打开源码目录中的 Build 文件夹，找到 Robin Desktop.app。' \
        'Open the Build folder in the source directory to find Robin Desktop.app.'
fi
finish 0
