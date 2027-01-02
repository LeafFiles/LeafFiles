#!/bin/bash
# 逻辑层测试：
#   1) 编译命令行版本（快速，适合开发迭代）
#   2) 同时构建 .app 并用真实 bundle 环境再跑一次（本地化与资源可用）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/native/WinFile"
BUILD="$ROOT/native/native-build"
mkdir -p "$BUILD"
OPT=-O
if [[ " ${*:-} " == *" --quick "* ]]; then OPT=-Onone; fi
TEST_ARGS=(--run-tests)
if [[ " ${*:-} " == *" --skip-device-tests "* ]]; then TEST_ARGS+=(--skip-device-tests); fi

CORE=(
  "$SRC/Localization.swift"
  "$SRC/NativeMenuLocalization.swift"
  "$SRC/ExternalFileRequests.swift"
  "$SRC/FinderIntegration.swift"
  "$SRC/FinderTags.swift"
  "$SRC/BrowserWindowCommands.swift"
  "$SRC/WindowBridge.swift"
  "$SRC/InterfaceStyle.swift"
  "$SRC/AppUpdatePolicy.swift"
  "$SRC/FolderPickerModel.swift"
  "$SRC/PathField.swift"
  "$SRC/SidebarFolderDrop.swift"
  "$SRC/Models.swift"
  "$SRC/FileSystemService.swift"
  "$SRC/PlacesService.swift"
  "$SRC/ClosureMenuItem.swift"
  "$SRC/ContextMenuCatcher.swift"
  "$SRC/FSEngine.swift"
  "$SRC/FileClipboard.swift"
  "$SRC/FileShelfStore.swift"
  "$SRC/FileShelfDestinations.swift"
  "$SRC/FileShelfDrop.swift"
  "$SRC/FileShelfPlacement.swift"
  "$SRC/QuickLookService.swift"
  "$SRC/DirectoryWatcher.swift"
  "$SRC/BrowserSession.swift"
  "$SRC/ImageTextIndex.swift"
  "$SRC/FileSearchCriteria.swift"
  "$SRC/FileSearchModel.swift"
  "$SRC/BatchRenameService.swift"
  "$SRC/FileProcessingService.swift"
  "$SRC/EditableTextFile.swift"
  "$SRC/FileKeyboardShortcuts.swift"
  "$SRC/InlineRename.swift"
  "$SRC/AppIconInstaller.swift"
  "$SRC/DuplicateFileService.swift"
  "$SRC/FileOperationHistory.swift"
  "$SRC/FileTransferService.swift"
  "$SRC/SavedWorkflows.swift"
  "$SRC/FolderComparison.swift"
  "$SRC/ComparisonCopy.swift"
  "$SRC/LocalTransferCenter.swift"
  "$SRC/BrowserModel.swift"
  "$SRC/TabManager.swift"
  "$SRC/ActiveTabReader.swift"
  "$SRC/TabDiagnostics.swift"
  "$SRC/AppDataService.swift"
  "$SRC/SoftwareDataService.swift"
  "$SRC/DownloadAttribution.swift"
  "$SRC/QQReceivedFilesService.swift"
  "$SRC/StorageCleanupService.swift"
  "$SRC/StorageCleanupModel.swift"
  "$SRC/WeChatCleanupService.swift"
  "$SRC/WeChatCleanupModel.swift"
  "$SRC/ArchiveService.swift"
  "$SRC/ArchiveWindowsNames.swift"
  "$SRC/ArchiveExtraction.swift"
  "$SRC/ArchivePreview.swift"
  "$SRC/ArchivePreviewModel.swift"
  "$SRC/ArchiveOpenService.swift"
  "$SRC/ThumbnailService.swift"
  "$SRC/FileIconService.swift"
  "$SRC/FileAssociations.swift"
  "$SRC/DefaultAppService.swift"
  "$SRC/SidebarPreferences.swift"
  "$SRC/SortOrderBridge.swift"
  "$SRC/LayoutPreferences.swift"
  "$SRC/TableDoubleClick.swift"
  "$SRC/FileTileMarker.swift"
  "$SRC/NativeIconGrid.swift"
  "$SRC/NativeFileTile.swift"
  "$ROOT/native/WinFileTests/AndroidProbe.swift"
  $(find "$SRC/Android" -name "*.swift" | sort)
)

echo "== 1) 命令行测试 =="
"$ROOT/native/build_mtp_helper.sh" >/dev/null
/usr/bin/swiftc -swift-version 5 "$OPT" \
  -target arm64-apple-macos13.0 \
  -framework AppKit -framework SwiftUI -framework Security -framework AVFoundation -framework AVKit \
  -o "$BUILD/WinFileTests" \
  "${CORE[@]}" \
  "$ROOT/native/WinFileTests/NativeTestSuite.swift" \
  "$ROOT/native/WinFileTests/cli-main.swift"
"$BUILD/WinFileTests" "${TEST_ARGS[@]}"
if [[ " ${*:-} " == *" --cli-only "* ]]; then exit 0; fi

echo
echo "== 2) 构建应用并在真实 bundle 中测试 =="
"$ROOT/native/build_native.sh" --in-place >/dev/null
APP="$(cat "$BUILD/last-built-app-path")"
"$APP/Contents/MacOS/WinFile" "${TEST_ARGS[@]}" | awk '
  { print }
  /^通过 [0-9]+ 项，失败 [0-9]+ 项$/ { reported = 1 }
  END { if (!reported) { print "应用测试在输出汇总前退出" > "/dev/stderr"; exit 1 } }
'

echo
echo "== 3) 页签切换冒烟测试（真实界面像素比对）=="
SMOKE_LOG="$(mktemp -t winfile-tabtest)"
SMOKE_STATUS=0
if [[ " ${*:-} " == *" --skip-device-tests "* ]]; then
  "$APP/Contents/MacOS/WinFile" --selftest-tabs "$SMOKE_LOG" --skip-device-tests || SMOKE_STATUS=$?
else
  "$APP/Contents/MacOS/WinFile" --selftest-tabs "$SMOKE_LOG" || SMOKE_STATUS=$?
fi
cat "$SMOKE_LOG"
rm -f "$SMOKE_LOG"

echo
echo "== 4) 文件快捷键冒烟测试 =="
SHORTCUT_LOG="$(mktemp -t winfile-shortcuts)"
trap 'rm -f "$SHORTCUT_LOG"' EXIT
SHORTCUT_STATUS=0
"$APP/Contents/MacOS/WinFile" --selftest-file-shortcuts "$SHORTCUT_LOG" --skip-device-tests || SHORTCUT_STATUS=$?
cat "$SHORTCUT_LOG"
if (( SMOKE_STATUS != 0 )); then exit "$SMOKE_STATUS"; fi
exit "$SHORTCUT_STATUS"
