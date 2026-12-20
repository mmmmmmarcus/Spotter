#!/bin/bash
# Compile and run every standalone harness with bounded parallelism.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SELF="$ROOT/scripts/test-all.sh"

TESTS=(
    fuzz
    app-identity-migration
    app-version
    file-resources
    ranking
    launcher-fallback
    launcher-sections
    calc
    clipboard
    clipboard-semantic
    clipboard-capture
    apple-shortcuts
    navigation
    dynamic-template
    clipboard-color
    raycast-import
    quick-clipboard
    scopes
    permissions
    file-search
    emoji
    sf-symbols
    custom-command
    commands
    world-clock
    kill-process
    selection-tools
    selected-text-capture
    translate
    apple-translate
    translation-alignment
    note
    note-editor
    note-ios
    text-replacement
    settings-sync
    update
    update-installer
    update-network
    update-feed-generator
    window-command
    background-task
    ai-chat
    ai-markdown
    ai-attachments
    local-ai
    openrouter-store
    quick-ai-chat
    dashboard-widgets
    weather-refresh
    calendar-schedule
    uptime
    theme
    quicklink
    hotkey
    menu-typeahead
    screenshot
    screenshot-interaction
    screenshot-ocr
)

usage() {
    echo "Usage: scripts/test-all.sh [--jobs N] [--list]" >&2
}

validate_manifest() {
    local listed
    local actual
    listed="$(printf '%s\n' "${TESTS[@]}" | sort)"
    actual="$(find Tools -maxdepth 1 -type f \( -name '*-test.swift' -o -name '*-test.py' \) \
        | sed -E 's#^Tools/##; s/-test\.(swift|py)$//' | sort)"
    if [ "$listed" != "$actual" ]; then
        echo "✗ scripts/test-all.sh and Tools/*-test.{swift,py} are out of sync." >&2
        diff -u <(printf '%s\n' "$listed") <(printf '%s\n' "$actual") || true
        exit 1
    fi
}

run_harness() {
    local name="$1"
    local output="$2"

    case "$name" in
        clipboard-semantic)
            swiftc -swift-version 6 Spotter/Plugins/Clipboard/ClipboardSemanticEngine.swift \
                Spotter/Plugins/Clipboard/ClipboardSemanticIndex.swift \
                Spotter/Plugins/Clipboard/ClipboardSemanticModels.swift \
                Spotter/Plugins/Clipboard/ClipboardSemanticSearch.swift \
                Spotter/Plugins/Clipboard/ClipboardEmbeddingClient.swift \
                Spotter/Plugins/Clipboard/ClipboardStore.swift \
                Spotter/Plugins/Clipboard/ClipboardColor.swift \
                Spotter/Plugins/Clipboard/ClipboardFilter.swift \
                Spotter/Plugins/Screenshot/ScreenshotFileName.swift \
                Tools/clipboard-semantic-test.swift -o "$output" && "$output"
            ;;
        local-ai)
            swiftc -swift-version 6 -parse-as-library Spotter/Plugins/AIChat/AIModelChoice.swift Spotter/Plugins/AIChat/LocalAIStore.swift Tools/local-ai-test.swift -o "$output" && "$output"
            ;;
        apple-shortcuts)
            swiftc -swift-version 6 Spotter/Plugins/AppleShortcuts/AppleShortcutTypes.swift \
                Tools/apple-shortcuts-test.swift -o "$output" && "$output"
            ;;
        navigation)
            swiftc -swift-version 6 Spotter/Plugins/Navigation/NavigationTypes.swift \
                Tools/navigation-test.swift -o "$output" && "$output"
            ;;
        dynamic-template)
            swiftc -swift-version 6 Spotter/Plugins/Infrastructure/DynamicTemplate.swift \
                Tools/dynamic-template-test.swift -o "$output" && "$output"
            ;;
        clipboard-color)
            swiftc -swift-version 6 Spotter/Plugins/Clipboard/ClipboardColor.swift \
                Tools/clipboard-color-test.swift -o "$output" && "$output"
            ;;
        raycast-import)
            swiftc -swift-version 6 Spotter/Core/RaycastImport/Zlib.swift \
                Spotter/Core/RaycastImport/Scrypt.swift Spotter/Core/RaycastImport/RaycastDecoder.swift \
                Spotter/Core/RaycastImport/RaycastLibraryImport.swift \
                Spotter/Plugins/TextReplacement/TextReplacementEngine.swift \
                Spotter/Plugins/Quicklinks/QuicklinkTypes.swift Tools/raycast-import-test.swift \
                -o "$output" && "$output"
            ;;
        app-identity-migration)
            swiftc -swift-version 6 Spotter/Core/AppIdentityMigration.swift \
                Tools/app-identity-migration-test.swift -o "$output" && "$output"
            ;;
        fuzz)
            swiftc -swift-version 6 Spotter/Core/SearchRelevance.swift \
                Tools/fuzz-test.swift -o "$output" && "$output"
            ;;
        file-resources)
            swiftc -swift-version 6 Spotter/Core/AppFileResources.swift Spotter/Core/ProcessPipe.swift \
                Tools/file-resources-test.swift -o "$output" && "$output"
            ;;
        app-version)
            swiftc -swift-version 6 Spotter/Core/AppVersion.swift \
                Tools/app-version-test.swift -o "$output" && "$output"
            ;;
        ranking)
            swiftc -swift-version 6 Spotter/Core/LauncherRankingStore.swift \
                Spotter/Core/SearchRelevance.swift Tools/ranking-test.swift \
                -o "$output" && "$output"
            ;;
        launcher-fallback)
            swiftc -swift-version 6 Spotter/Core/LauncherFallback.swift \
                Spotter/Core/TerminalCommandRunner.swift Tools/launcher-fallback-test.swift \
                -o "$output" && "$output"
            ;;
        launcher-sections)
            swiftc -swift-version 6 Spotter/Core/LauncherSections.swift \
                Tools/launcher-sections-test.swift -o "$output" && "$output"
            ;;
        calc)
            swiftc Spotter/Core/Calculator/*.swift \
                Spotter/Plugins/CurrencyConversion/CalcCurrency.swift \
                Spotter/Plugins/CurrencyConversion/CurrencyData.generated.swift \
                Tools/calc-test.swift -o "$output" && "$output"
            ;;
        clipboard-capture)
            swiftc -swift-version 6 Spotter/Plugins/Clipboard/ClipboardCapture.swift \
                Tools/clipboard-capture-test.swift -o "$output" && "$output"
            ;;
        quick-clipboard)
            swiftc -swift-version 6 Spotter/Core/AppLog.swift Spotter/Core/ImageThumbnail.swift \
                Spotter/Plugins/Clipboard/ClipboardStore.swift \
                Spotter/Plugins/Clipboard/ClipboardColor.swift \
                Spotter/Plugins/Clipboard/ClipboardFilter.swift \
                Spotter/Plugins/Clipboard/QuickClipboardPresentation.swift \
                Spotter/Plugins/Clipboard/QuickClipboardAnchor.swift \
                Spotter/Plugins/Clipboard/QuickClipboardMenuView.swift \
                Spotter/Plugins/Clipboard/QuickClipboardMotion.swift \
                Spotter/Plugins/Screenshot/ScreenshotFileName.swift \
                Tools/quick-clipboard-test.swift -o "$output" && "$output"
            ;;
        clipboard)
            swiftc -swift-version 6 Spotter/Plugins/Clipboard/ClipboardStore.swift \
                Spotter/Plugins/Clipboard/ClipboardColor.swift \
                Spotter/Plugins/Clipboard/ClipboardTextIndexer.swift \
                Spotter/Plugins/Clipboard/ClipboardShortcutMigration.swift \
                Spotter/Plugins/Clipboard/ClipboardFilter.swift \
                Spotter/Plugins/Clipboard/QuickClipboardPresentation.swift \
                Spotter/Plugins/Screenshot/ScreenshotFileName.swift \
                Tools/clipboard-test.swift -o "$output" && "$output"
            ;;
        file-search)
            swiftc -swift-version 6 Spotter/Plugins/FileSearch/FileSearchTypes.swift \
                Spotter/Plugins/FileSearch/FileIndexCrawler.swift \
                Spotter/Plugins/FileSearch/FileIndexSnapshot.swift \
                Spotter/Plugins/FileSearch/FileIndex.swift Tools/file-search-test.swift \
                -o "$output" && "$output"
            ;;
        scopes)
            swiftc -swift-version 6 Spotter/Core/SearchScopes.swift \
                Tools/scopes-test.swift -o "$output" && "$output"
            ;;
        permissions)
            swiftc -swift-version 6 -parse-as-library Spotter/Core/PermissionsProbe.swift \
                Tools/permissions-test.swift -o "$output" && "$output"
            ;;
        emoji)
            swiftc Spotter/Plugins/EmojiSymbols/EmojiCatalog.swift \
                Spotter/Plugins/EmojiSymbols/EmojiGridGeometry.swift \
                Spotter/Plugins/EmojiSymbols/EmojiData.generated.swift \
                Tools/emoji-test.swift -o "$output" && "$output"
            ;;
        custom-command)
            swiftc -swift-version 6 Spotter/Core/CustomCommand.swift \
                Spotter/Core/ShellCommandRunner.swift Tools/custom-command-test.swift \
                -o "$output" && "$output"
            ;;
        commands)
            swiftc -swift-version 6 Spotter/Plugins/Infrastructure/PluginTypes.swift \
                Spotter/Plugins/Infrastructure/PluginCommandSnapshot.swift \
                Spotter/Core/CommandID.swift \
                Spotter/Plugins/Commands/SystemCommand.swift Tools/commands-test.swift \
                -o "$output" && "$output"
            ;;
        world-clock)
            swiftc -swift-version 6 Spotter/Plugins/Infrastructure/PluginTypes.swift \
                Spotter/Plugins/WorldClock/WorldClockEngine.swift \
                Spotter/Plugins/WorldClock/WorldClockMapGeometry.swift \
                Spotter/Plugins/WorldClock/WorldClockStore.swift Tools/world-clock-test.swift \
                -o "$output" && "$output"
            ;;
        kill-process)
            swiftc -swift-version 6 Spotter/Plugins/KillProcess/KillProcessEngine.swift \
                Tools/kill-process-test.swift -o "$output" && "$output"
            ;;
        selected-text-capture)
            swiftc -swift-version 6 Spotter/Core/SelectedTextReader.swift \
                Spotter/Core/SelectedTextCapture.swift \
                Spotter/Plugins/AIChat/AISpellingResponse.swift \
                Spotter/Plugins/AIChat/AISelectionReplacement.swift \
                Spotter/Core/SelectionCopyCapture.swift Tools/selected-text-capture-test.swift \
                -o "$output" && "$output"
            ;;
        selection-tools)
            swiftc -swift-version 6 Spotter/Plugins/Infrastructure/PluginTypes.swift \
                Spotter/Plugins/SelectionTools/SelectionToolsTypes.swift \
                Spotter/Plugins/SelectionTools/SearchURLBuilder.swift \
                Spotter/Plugins/SelectionTools/SelectionToolsResults.swift \
                Tools/selection-tools-test.swift -o "$output" && "$output"
            ;;
        translation-alignment)
            swiftc -swift-version 6 Spotter/Plugins/Translate/TranslationWordAlignment.swift \
                Spotter/Plugins/Translate/TranslationAlignmentClient.swift Tools/translation-alignment-test.swift \
                -o "$output" && "$output"
            ;;
        apple-translate)
            swiftc -swift-version 6 Spotter/Plugins/Translate/TranslateTypes.swift \
                Spotter/Plugins/Translate/AppleTranslator.swift \
                Tools/apple-translate-test.swift -o "$output" && "$output"
            ;;
        translate)
            swiftc -swift-version 6 Spotter/Plugins/Infrastructure/PluginTypes.swift \
                Spotter/Plugins/Translate/TranslateTypes.swift \
                Spotter/Plugins/Translate/TranslateResults.swift \
                Tools/translate-test.swift -o "$output" && "$output"
            ;;
        note)
            swiftc -swift-version 6 Spotter/Plugins/Note/NoteEngine.swift \
                Spotter/Plugins/Note/NoteStore.swift Spotter/Plugins/Note/NoteSyncDocument.swift \
                Spotter/Plugins/Note/NoteFolderDocument.swift \
                Spotter/Plugins/Note/NoteFolderIO.swift \
                Spotter/Plugins/Note/NoteSwipeNavigation.swift \
                Spotter/Plugins/Note/NotePaperRules.swift \
                Tools/note-test.swift -o "$output" && "$output"
            ;;
        note-editor)
            swiftc -swift-version 6 Spotter/Core/Theme.swift Spotter/Core/LocalTextPasteTarget.swift \
                Spotter/Plugins/Note/NoteEngine.swift Spotter/Plugins/Note/NoteMarkdownEditor.swift \
                Spotter/Plugins/Note/NoteSwipeNavigation.swift Spotter/Plugins/Note/NotePaperRules.swift \
                Spotter/Core/Calculator/*.swift \
                Spotter/Plugins/CurrencyConversion/CalcCurrency.swift \
                Spotter/Plugins/CurrencyConversion/CurrencyData.generated.swift \
                Tools/note-editor-test.swift -o "$output" && "$output"
            ;;
        note-ios)
            swiftc -swift-version 6 Spotter/Plugins/Note/NoteEngine.swift \
                SpotterNotes/NoteInputRules.swift SpotterNotes/NoteSwitchMotion.swift \
                Spotter/Core/Calculator/*.swift \
                Spotter/Plugins/CurrencyConversion/CalcCurrency.swift \
                Spotter/Plugins/CurrencyConversion/CurrencyData.generated.swift \
                Tools/note-ios-test.swift -o "$output" && "$output"
            ;;
        text-replacement)
            swiftc -swift-version 6 Spotter/Plugins/TextReplacement/TextReplacementEngine.swift \
                Spotter/Plugins/TextReplacement/TextReplacementStore.swift \
                Tools/text-replacement-test.swift -o "$output" && "$output"
            ;;
        settings-sync)
            swiftc -swift-version 6 Spotter/Core/Backup/SettingsSyncFile.swift \
                Spotter/Plugins/AIChat/AIModelChoice.swift \
                Spotter/Core/Backup/PluginShortcutSync.swift \
                Spotter/Core/Backup/SettingsBackupData.swift \
                Tools/settings-sync-test.swift -o "$output" && "$output"
            ;;
        update)
            swiftc -swift-version 6 Spotter/Core/UpdateFeed.swift \
                Spotter/Core/UpdatePresentation.swift Tools/update-test.swift -o "$output" && "$output"
            ;;
        update-feed-generator)
            python3 Tools/update-feed-generator-test.py
            ;;
        update-network)
            swiftc -swift-version 6 Spotter/Core/UpdateFeed.swift Spotter/Core/UpdatePresentation.swift \
                Spotter/Core/UpdateCheckPolicy.swift Spotter/Core/UpdateInstaller.swift \
                Spotter/Core/UpdateStore.swift Tools/update-network-test.swift -o "$output" && "$output"
            ;;
        update-installer)
            swiftc -swift-version 6 Spotter/Core/UpdateInstaller.swift Tools/update-installer-test.swift -o "$output" && "$output"
            ;;
        window-command)
            swiftc -swift-version 6 Spotter/Plugins/WindowManagement/WindowCommand.swift \
                Spotter/Plugins/WindowManagement/WindowLayout.swift \
                Spotter/Plugins/WindowManagement/WindowActionMemory.swift \
                Tools/window-command-test.swift -o "$output" && "$output"
            ;;
        background-task)
            swiftc -swift-version 6 Spotter/Core/BackgroundTaskStore.swift \
                Tools/background-task-test.swift -o "$output" && "$output"
            ;;
        calendar-schedule)
            swiftc -swift-version 6 \
                Spotter/Plugins/CalendarSchedule/CalendarScheduleEngine.swift \
                Spotter/Plugins/CalendarSchedule/ScheduleNotes.swift \
                Spotter/Plugins/CalendarSchedule/ScheduleLayout.swift \
                Tools/calendar-schedule-test.swift -o "$output" && "$output"
            ;;
        sf-symbols)
            swiftc -swift-version 6 Spotter/Plugins/SFSymbols/SFSymbolCatalog.swift \
                Spotter/Plugins/SFSymbols/SFSymbolStore.swift Spotter/Plugins/SFSymbols/SFSymbolCLI.swift Tools/sf-symbols-test.swift -o "$output" && "$output"
            ;;
        quick-ai-chat)
            swiftc -swift-version 6 Spotter/Core/WindowDragCursor.swift Spotter/Core/PaletteDragHandle.swift Spotter/Core/Theme.swift Spotter/Plugins/Note/NoteEngine.swift \
                Spotter/Plugins/AIChat/AIModelChoice.swift \
                Spotter/Plugins/AIChat/AIChatTypes.swift \
                Spotter/Plugins/AIChat/AISpellingResponse.swift \
                Spotter/Plugins/AIChat/AICommand.swift Spotter/Plugins/AIChat/AIChatSelectionPrompts.swift \
                Spotter/Plugins/AIChat/AIChatStore.swift Spotter/Plugins/AIChat/QuickAIChatLayout.swift \
                Spotter/Plugins/AIChat/QuickAIChatPanel.swift Spotter/Plugins/AIChat/AIChatPasteboardContent.swift \
                Spotter/Plugins/AIChat/QuickAIChatController.swift \
                Tools/quick-ai-chat-test.swift -o "$output" && "$output"
            ;;
        ai-attachments)
            swiftc -swift-version 6 Spotter/Plugins/AIChat/AIChatAttachmentReader.swift \
                Spotter/Plugins/AIChat/AIChatTypes.swift Spotter/Plugins/AIChat/AIModelChoice.swift \
                Tools/ai-attachments-test.swift -o "$output" && "$output"
            ;;
        ai-markdown)
            swiftc -swift-version 6 Spotter/Core/Theme.swift Spotter/Plugins/Note/NoteEngine.swift \
                Spotter/Plugins/AIChat/AIChatLink.swift Tools/ai-markdown-test.swift -o "$output" && "$output"
            ;;
        ai-chat)
            swiftc -swift-version 6 Spotter/Plugins/AIChat/AIChatTypes.swift \
                Spotter/Plugins/AIChat/AISpellingResponse.swift \
                Spotter/Plugins/AIChat/AIModelChoice.swift \
                Spotter/Plugins/AIChat/AIChatSelectionPrompts.swift \
                Spotter/Plugins/AIChat/AICommand.swift \
                Spotter/Plugins/AIChat/AICommandStore.swift \
                Spotter/Core/OpenRouterStream.swift \
                Spotter/Core/OpenRouterModelCatalog.swift Tools/ai-chat-test.swift \
                -o "$output" && "$output"
            ;;
        openrouter-store)
            swiftc -swift-version 6 Spotter/Plugins/AIChat/AIModelChoice.swift \
                Spotter/Plugins/AIChat/AIChatTypes.swift \
                Spotter/Core/OpenRouterStore.swift Spotter/Core/OpenRouterStream.swift \
                Spotter/Core/OpenRouterModelCatalog.swift Tools/openrouter-store-test.swift \
                -o "$output" && "$output"
            ;;
        weather-refresh)
            swiftc -swift-version 6 Spotter/Plugins/DashboardWidgets/DashboardWidgetsEngine.swift \
                Spotter/Plugins/DashboardWidgets/DashboardWeatherEngine.swift \
                Spotter/Plugins/DashboardWidgets/DashboardWeatherStore.swift \
                Tools/weather-refresh-test.swift -o "$output" && "$output"
            ;;
        dashboard-widgets)
            swiftc -swift-version 6 \
                Spotter/Plugins/DashboardWidgets/DashboardWidgetsEngine.swift \
                Spotter/Plugins/DashboardWidgets/DashboardWeatherEngine.swift \
                Spotter/Plugins/DashboardWidgets/DashboardMusicEngine.swift \
                Spotter/Plugins/DashboardWidgets/DashboardDeviceBatteryEngine.swift \
                Spotter/Plugins/DashboardWidgets/DashboardFileInfoEngine.swift \
                Tools/dashboard-widgets-test.swift -o "$output" && "$output"
            ;;
        uptime)
            swiftc -swift-version 6 Spotter/Plugins/Uptime/UptimeEngine.swift \
                Tools/uptime-test.swift -o "$output" && "$output"
            ;;
        theme)
            swiftc -swift-version 6 Spotter/Core/Theme.swift \
                Spotter/Plugins/Note/NoteEngine.swift \
                Tools/theme-test.swift -o "$output" && "$output"
            ;;
        quicklink)
            swiftc -swift-version 6 Spotter/Plugins/Quicklinks/QuicklinkTypes.swift \
                Spotter/Plugins/Quicklinks/QuicklinkStore.swift Tools/quicklink-test.swift \
                -o "$output" && "$output"
            ;;
        hotkey)
            swiftc -swift-version 6 Spotter/Core/HotKey/DoubleTapDetector.swift \
                Spotter/Core/HotKey/DoubleTapModifier.swift \
                Spotter/Core/HotKey/HyperKeyHoldMachine.swift \
                Spotter/Core/HotKey/HyperKey.swift Tools/hotkey-test.swift \
                -o "$output" && "$output"
            ;;
        menu-typeahead)
            swiftc -swift-version 6 Spotter/Core/SearchRelevance.swift \
                Spotter/Core/PaletteMenuTypeahead.swift Tools/menu-typeahead-test.swift \
                -o "$output" && "$output"
            ;;
        screenshot-interaction)
            swiftc -swift-version 6 Spotter/Core/Theme.swift Spotter/Plugins/Note/NoteEngine.swift \
                Spotter/Core/AppLog.swift Spotter/Plugins/Screenshot/ScreenshotGeometry.swift \
                Spotter/Plugins/Screenshot/ScreenshotElementPicker.swift \
                Spotter/Plugins/Screenshot/ScreenshotCursor.swift \
                Spotter/Plugins/Screenshot/ScreenshotSelectionView.swift Spotter/Plugins/Screenshot/ScreenshotPointerCapture.swift \
                Tools/screenshot-interaction-test.swift -o "$output" && "$output"
            ;;
        screenshot-ocr)
            swiftc -swift-version 6 -parse-as-library Spotter/Plugins/Screenshot/ScreenshotTextLayout.swift \
                Spotter/Plugins/Screenshot/ScreenshotTextRecognizer.swift \
                Tools/screenshot-ocr-test.swift -o "$output" && "$output"
            ;;
        screenshot)
            swiftc -swift-version 6 -framework CoreGraphics -framework CoreText \
                -framework ImageIO -framework UniformTypeIdentifiers \
                Spotter/Plugins/Screenshot/ScreenshotWindowPicker.swift \
                Spotter/Plugins/Screenshot/ScreenshotElementPicker.swift \
                Spotter/Plugins/Screenshot/ScreenshotGeometry.swift \
                Spotter/Plugins/Screenshot/ScreenshotColorSampler.swift \
                Spotter/Plugins/Screenshot/ScreenshotImageProcessor.swift \
                Spotter/Plugins/Screenshot/ScreenshotAnnotation.swift \
                Spotter/Plugins/Screenshot/ScreenshotTextLayout.swift \
                Spotter/Plugins/Screenshot/ScreenshotFileName.swift \
                Tools/screenshot-test.swift -o "$output" && "$output"
            ;;
        *)
            echo "Unknown test harness: $name" >&2
            return 2
            ;;
    esac
}

run_child() {
    local name="$1"
    local test_root="$2"
    local case_root="$test_root/$name"
    local started
    local status

    mkdir -p "$case_root/tmp"
    started="$(date +%s)"
    set +e
    (
        cd "$ROOT"
        TMPDIR="$case_root/tmp" run_harness "$name" "$case_root/test"
    ) >"$case_root/output.log" 2>&1
    status=$?
    set -e
    printf '%s %s\n' "$status" "$(( $(date +%s) - started ))" >"$case_root/status"
    return "$status"
}

if [ "${1:-}" = "--run-case" ]; then
    [ "$#" -eq 3 ] || { usage; exit 2; }
    run_child "$2" "$3"
    exit $?
fi

JOBS="${SPOTTER_TEST_JOBS:-4}"
LIST_ONLY=false
while [ "$#" -gt 0 ]; do
    case "$1" in
        --jobs)
            [ "$#" -ge 2 ] || { usage; exit 2; }
            JOBS="$2"
            shift 2
            ;;
        --list)
            LIST_ONLY=true
            shift
            ;;
        *)
            usage
            exit 2
            ;;
    esac
done

if [ "$LIST_ONLY" = true ]; then
    printf '%s\n' "${TESTS[@]}"
    exit 0
fi
if [[ ! "$JOBS" =~ ^[1-9][0-9]*$ ]] || [ "$JOBS" -gt 16 ]; then
    echo "✗ --jobs must be an integer from 1 through 16." >&2
    exit 2
fi
command -v swiftc >/dev/null || { echo "✗ swiftc is required." >&2; exit 1; }
command -v xargs >/dev/null || { echo "✗ xargs is required." >&2; exit 1; }
validate_manifest

TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/spotter-tests.XXXXXX")"
cleanup_tests() {
    case "$TEST_ROOT" in
        */spotter-tests.*) rm -rf "$TEST_ROOT" ;;
    esac
}
trap cleanup_tests EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
STARTED="$(date +%s)"

echo "▸ Running ${#TESTS[@]} standalone harnesses with $JOBS workers…"
set +e
printf '%s\n' "${TESTS[@]}" \
    | xargs -P "$JOBS" -I '{}' "$SELF" --run-case '{}' "$TEST_ROOT"
XARGS_STATUS=$?
set -e

FAILURES=0
for name in "${TESTS[@]}"; do
    if [ ! -f "$TEST_ROOT/$name/status" ]; then
        echo "FAIL  $name (did not report a result)"
        FAILURES=$((FAILURES + 1))
        continue
    fi
    read -r status duration <"$TEST_ROOT/$name/status"
    if [ "$status" -eq 0 ]; then
        echo "PASS  $name (${duration}s)"
    else
        echo "FAIL  $name (${duration}s)"
        FAILURES=$((FAILURES + 1))
    fi
done

if [ "$FAILURES" -ne 0 ] || [ "$XARGS_STATUS" -ne 0 ]; then
    echo
    echo "Failure output:"
    for name in "${TESTS[@]}"; do
        if [ -f "$TEST_ROOT/$name/status" ]; then
            read -r status _ <"$TEST_ROOT/$name/status"
            [ "$status" -eq 0 ] && continue
        fi
        echo
        echo "[$name]"
        if [ -f "$TEST_ROOT/$name/output.log" ]; then
            sed -n '1,240p' "$TEST_ROOT/$name/output.log"
        else
            echo "No log was produced."
        fi
    done
    echo
    echo "✗ $FAILURES of ${#TESTS[@]} harnesses failed."
    exit 1
fi

echo "✓ All ${#TESTS[@]} harnesses passed in $(( $(date +%s) - STARTED ))s."
