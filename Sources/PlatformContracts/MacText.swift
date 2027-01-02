import Foundation
import os

/// Native AppKit strings. Use MacUI.strings in a localized bundle for overrides.
/// Embedded Traditional Chinese defaults are also available to SwiftPM tests.
public enum MacText {
    private static let language = OSAllocatedUnfairLock(initialState: false)
    public static var english: Bool {
        get { language.withLock { $0 } }
        set { language.withLock { $0 = newValue } }
    }
    public static func choose(_ en: String, _ zh: String) -> String { english ? en : zh }

    private static func text(_ key: String, _ fallback: String) -> String {
        Bundle.main.localizedString(forKey: key, value: fallback, table: "MacUI")
    }
    public static var editMenu: String { choose("Edit", text("editMenu", "編輯")) }
    public static var copyResult: String { choose("Copy Image", text("copyResult", "複製圖片")) }
    public static var pasteBase: String { choose("Paste Image", text("pasteBase", "貼上圖片")) }
    public static var duplicateObject: String { choose("Duplicate", text("duplicateObject", "複製物件")) }
    public static var deleteObject: String { choose("Delete", text("deleteObject", "刪除物件")) }
    public static var frontObject: String { choose("Bring to Front", text("frontObject", "移到最前")) }
    public static var backObject: String { choose("Send to Back", text("backObject", "移到最後")) }
    public static var toolsMenu: String { choose("Tools", text("toolsMenu", "工具")) }
    public static var applyCrop: String { choose("Apply Crop", text("applyCrop", "套用裁剪")) }
    public static var resizeImage: String { choose("Resize Image…", text("resizeImage", "調整圖片尺寸…")) }
    public static var rotateRight: String { choose("Rotate Right 90°", text("rotateRight", "順時針旋轉 90°")) }
    public static var rotateLeft: String { choose("Rotate Left 90°", text("rotateLeft", "逆時針旋轉 90°")) }
    public static var rotateHalf: String { choose("Rotate 180°", text("rotateHalf", "旋轉 180°")) }
    public static var appSettings: String { choose("Settings…", text("appSettings", "設定…")) }
    public static var toolSettings: String { choose("Tool Shortcuts…", text("toolSettings", "工具快捷鍵設定…")) }
    public static var undoEdit: String { choose("Undo", text("undoEdit", "還原")) }
    public static var redoEdit: String { choose("Redo", text("redoEdit", "重做")) }
    public static var revealMovie: String { choose("Show Last Recording", text("revealMovie", "顯示上次錄影檔案")) }
    public static var fileMenu: String { choose("File", text("fileMenu", "檔案")) }
    public static var openFile: String { choose("Open Image or Project…", text("openFile", "開啟圖片／專案…")) }
    public static var saveAs: String { choose("Save Project As…", text("saveAs", "另存專案…")) }
    public static var exportImage: String { choose("Export Image…", text("exportImage", "匯出圖片…")) }
    public static var historyMenu: String { choose("History…", text("historyMenu", "過往工作…")) }
    public static var revealRecovery: String { choose("Show Recovery Folder", text("revealRecovery", "開啟恢復資料夾")) }
    public static var closeEditor: String { choose("Close Window", text("closeEditor", "關閉視窗")) }
    public static var viewMenu: String { choose("View", text("viewMenu", "顯示")) }
    public static var fitImage: String { choose("Fit to Window", text("fitImage", "適合視窗")) }
    public static var actualSize: String { choose("Actual Size", text("actualSize", "實際大小")) }
    public static var zoomIn: String { choose("Zoom In", text("zoomIn", "放大")) }
    public static var zoomOut: String { choose("Zoom Out", text("zoomOut", "縮小")) }
    public static var qualityLabel: String { choose("Quality", text("qualityLabel", "品質")) }
    public static var backgroundLabel: String { choose("Background", text("backgroundLabel", "透明區底色")) }
    public static var captureMenu: String { choose("Capture", text("captureMenu", "擷取")) }
    public static var displayEditor: String { choose("Full Screen", text("displayEditor", "全螢幕速拍")) }
    public static var windowEditor: String { choose("Capture Window…", text("windowEditor", "視窗速拍…")) }
    public static var regionEditor: String { choose("Capture Region in Editor", text("regionEditor", "十字框選並開啟編輯器")) }
    public static var captureSettings: String { choose("Capture Settings…", text("captureSettings", "擷取設定…")) }
    public static var cancelled: String { choose("Cancelled", text("cancelled", "已取消")) }
    public static let permission = text("permission", "請在系統設定 → 隱私權與安全性 → 螢幕與系統音訊錄製，允許 Capto 擷取螢幕。圖片編輯仍可使用。")
    public static let invalidFolder = text("invalidFolder", "錄影資料夾設定無效，請在設定中重新選擇。")
    public static let unwritableFolder = text("unwritableFolder", "錄影資料夾不存在或無法寫入，請在設定中重新選擇。")
    public static let filenameTaken = text("filenameTaken", "錄影檔名已存在。")
    public static let videoEncoder = text("videoEncoder", "無法建立影片編碼器。")
    public static let audioEncoder = text("audioEncoder", "無法建立系統音訊編碼器。")
    public static let createMovie = text("createMovie", "無法建立錄影檔案。")
    public static let videoWrite = text("videoWrite", "影片寫入失敗。")
    public static let audioWrite = text("audioWrite", "系統音訊寫入失敗。")
    public static let finalizing = text("finalizing", "錄影已在完成寫檔。")
    public static let encoderStopped = text("encoderStopped", "影片編碼器已停止寫入。")
    public static let lastFrame = text("lastFrame", "影片編碼器未能完成最後畫面。")
    public static let emptyMovie = text("emptyMovie", "沒有取得影片畫面；未保存空白影片。")
    public static let lastWrite = text("lastWrite", "最後影片畫面寫入失敗。")
    public static let incomplete = text("incomplete", "錄影未完成寫檔。")
    public static let alreadyRecording = text("alreadyRecording", "已有錄影進行中。")
    public static let displayGone = text("displayGone", "目標螢幕已移除。")
    public static let invalidRegion = text("invalidRegion", "錄影範圍無效。")
    public static let noMovie = text("noMovie", "目前沒有可停止的錄影。")
    public static let keyModifiers = text("keyModifiers", "請按至少兩個修飾鍵及一個英文字母。")
    public static let reservedKey = text("reservedKey", "這組快捷鍵已用於常見編輯或 App 操作。")
    public static let toolConflict = text("toolConflict", "這組快捷鍵與工具快捷鍵重複。")
    public static let captureConflict = text("captureConflict", "這組快捷鍵與擷取選單重複。")
    public static let readKeys = text("readKeys", "無法讀取系統快捷鍵（%d）；原快捷鍵已保留。")
    public static let keyUsed = text("keyUsed", "這組快捷鍵已由系統使用；原快捷鍵已保留。")
    public static let registerKey = text("registerKey", "快捷鍵無法註冊（%d）；原快捷鍵已保留。")
    public static let listenKey = text("listenKey", "無法監聽快捷鍵（%d）；原快捷鍵已保留。")
    public static let supportedKey = text("supportedKey", "請使用字母、數字、符號或功能鍵；保留 Esc、Tab、方向及編輯鍵。")
    public static let globalModifier = text("globalModifier", "全域快捷鍵須包含 Command、Control 或 Option。")
    public static let keyConflict = text("keyConflict", "快捷鍵重複或與現有操作衝突；原設定已保留。")
    public static let imageEncoder = text("imageEncoder", "無法建立圖片編碼器。")
    public static let encodeImage = text("encodeImage", "圖片編碼失敗。")
    public static let imageTooLarge = text("imageTooLarge", "圖片太大，無法分配輸出記憶體。")
    public static let sourceSize = text("sourceSize", "原圖尺寸與專案不一致。")
    public static let renderImage = text("renderImage", "無法產生成品。")
    public static let noClipboardImage = text("noClipboardImage", "剪貼簿沒有 PNG／TIFF 圖片。")
    public static let tiff = text("tiff", "無法轉換 TIFF。")
    public static let clipboardWrite = text("clipboardWrite", "剪貼簿寫入失敗。")
    public static let clipboardAnnotation = text("clipboardAnnotation", "剪貼簿標註")
    public static let copyAnnotation = text("copyAnnotation", "無法複製標註。")
    public static let relaunchMissing = text("relaunchMissing", "找不到重新啟動程式；目前工作仍保留，請重新建置完整 App。")
    public static let regionSize = text("regionSize", "%ld × %ld px")
    public static var regionSizeWithKey: String { choose("%ld × %ld px  ·  Esc to cancel", text("regionSizeWithKey", "%ld × %ld px  ·  Esc 取消")) }
    public static let windowLabel = text("windowLabel", "%@ — %@")
    public static let application = text("application", "App")
    public static let displayLabel = text("displayLabel", "%@ · %ld × %ld")
    public static let sourceLabel = text("sourceLabel", "%@ · #%u")
    public static var recordTitle: String { choose("Capto · Record Area", text("recordTitle", "Capto 框選錄影")) }
    public static let noWindow = text("noWindow", "目前沒有可擷取的視窗。")
    public static var untitledWindow: String { choose("Untitled window", text("untitledWindow", "未命名視窗")) }
    public static var chooseWindow: String { choose("Select Window", text("chooseWindow", "選擇要速拍的視窗")) }
    public static var windowHelp: String { choose("Capture only the selected window.", text("windowHelp", "只擷取選中的視窗。")) }
    public static var windowSearchPlaceholder: String { choose("Search app or window title…", text("windowSearchPlaceholder", "搜尋 App 或視窗名稱…")) }
    public static var windowCount: String { choose("%ld windows", text("windowCount", "%ld 個視窗")) }
    public static var windowPickerHint: String { choose("Double-click a thumbnail or press Return to capture", text("windowPickerHint", "點兩下縮圖或按 Return 直接擷取")) }
    public static var windowNoMatch: String { choose("No matching windows", text("windowNoMatch", "找不到符合的視窗")) }
    public static var captureWindow: String { choose("Capture Window", text("captureWindow", "擷取視窗")) }
    public static var displayHighlightHint: String { choose("Click to capture this screen · Move pointer to switch · Esc to cancel", text("displayHighlightHint", "點擊擷取此螢幕 · 移動滑鼠切換螢幕 · Esc 取消")) }
    public static var displayHighlightHintSingle: String { choose("Click to capture this screen · Esc to cancel", text("displayHighlightHintSingle", "點擊擷取此螢幕 · Esc 取消")) }
    public static var displayHighlightHintNoKey: String { choose("Click to capture this screen · Move pointer to switch", text("displayHighlightHintNoKey", "點擊擷取此螢幕 · 移動滑鼠切換螢幕")) }
    public static var capture: String { choose("Capture", text("capture", "擷取")) }
    public static var cancel: String { choose("Cancel", text("cancel", "取消")) }
    public static let windowGone = text("windowGone", "目標視窗已不存在，請重新選擇。")
    public static var display: String { choose("Display", text("display", "顯示器")) }
    public static var chooseDisplay: String { choose("Select a display", text("chooseDisplay", "選擇全螢幕速拍的顯示器")) }
    public static let invalidDisplay = text("invalidDisplay", "未選擇有效顯示器。")
    public static let noDisplay = text("noDisplay", "目前沒有可錄影的螢幕。")
    public static var captureTitle: String { choose("Capto · Select Area", text("captureTitle", "Capto 框選速拍")) }
    public static var openApp: String { choose("Open %@", text("openApp", "開啟 %@")) }
    public static var quitApp: String { choose("Quit %@", text("quitApp", "結束 %@")) }
    public static let appName = text("appName", "Capto")
    public static let labName = text("labName", "Capto Lab")
    public static let labBadge = text("labBadge", "Lab")
    public static let quitKey = text("quitKey", "⌘Q")
    public static let globalKeys = text("globalKeys", "⌃⌥⇧")
    public static var stop: String { choose("Stop Recording", text("stop", "停止錄影")) }
    public static var copyRegion: String { choose("Copy Region", text("copyRegion", "框選並複製")) }
    public static var copyDisplay: String { choose("Copy Full Screen", text("copyDisplay", "全螢幕並複製")) }
    public static var copyWindow: String { choose("Copy Window", text("copyWindow", "視窗並複製")) }
    public static var record: String { choose("Record Area", text("record", "區域錄影")) }
    public static var checkUpdates: String { choose("Check for Updates…", text("checkUpdates", "檢查更新…")) }
    public static var resumeUpdate: String { choose("Resume Update", text("resumeUpdate", "繼續安裝更新")) }
    public static var letterOnly: String { choose("Use a letter from A to Z.", text("letterOnly", "請使用英文字母")) }
    public static var unsupported: String { choose("Unsupported action", text("unsupported", "不支援的操作")) }
    public static var canvasText: String { choose("Canvas text", text("canvasText", "畫布文字")) }
    public static var canvasHelp: String { choose("Return for a new line, Command-Return to finish, Esc to cancel.", text("canvasHelp", "Return 換行，Command Return 完成，Escape 取消。")) }
}
