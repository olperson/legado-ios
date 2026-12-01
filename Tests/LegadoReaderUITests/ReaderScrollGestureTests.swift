import XCTest
import UIKit
import Vision

@MainActor
final class ReaderScrollGestureTests: XCTestCase {
    func testLocalBackupHistoryRestoreWithoutWebDAV() throws {
        let app = launchBackupSettings()
        defer { app.terminate() }
        setBackupOption("按间隔备份", enabled: false, in: app)
        setBackupOption("每日定时备份", enabled: false, in: app)

        let name = try createLocalBackup(in: app)
        setBackupOption("按间隔备份", enabled: true, in: app)
        setBackupOption("每日定时备份", enabled: true, in: app)

        tapBackupButton(app.buttons["从本机选择备份恢复"], in: app, towardBottom: false)
        XCTAssertTrue(app.navigationBars["本机备份"].waitForExistence(timeout: 10), backupState(in: app))
        let item = app.buttons["backup.local." + name]
        XCTAssertTrue(item.waitForExistence(timeout: 10) && item.isHittable, backupState(in: app))
        item.tap()
        finishBackupRestore(named: name, checking: ["按间隔备份", "每日定时备份"], in: app)
    }

    func testLocalZIPBackupAndRestoreWithoutWebDAV() throws {
        let app = launchBackupSettings()
        defer { app.terminate() }
        setBackupOption("按间隔备份", enabled: false, in: app)

        let name = try createLocalBackup(in: app)
        setBackupOption("按间隔备份", enabled: true, in: app)

        let pick = app.buttons["选择 ZIP 文件恢复"]
        tapBackupButton(pick, in: app, towardBottom: false)
        let cancelLabels = ["Cancel", "Close", "Dismiss", "取消", "关闭", "關閉"]
        let cancel = try XCTUnwrap(filesElement(in: app, timeout: 45) { owner in
            owner.buttons.matching(NSPredicate(format: "label IN[c] %@ OR identifier IN[c] %@",
                                               cancelLabels, cancelLabels + ["CancelButton", "CloseButton", "xmark"])).firstMatch
        }, "Files did not present a cancellable picker. " + backupState(in: app))
        cancel.tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            pick.isHittable && !cancel.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 15), .completed, backupState(in: app))
        XCTAssertFalse(app.alerts["恢复所选备份？"].exists)
        tapBackupButton(pick, in: app, towardBottom: false)

        let file = try XCTUnwrap(backupInFiles(named: name, in: app),
                                 "Files did not show the local ZIP " + name + ". " + backupState(in: app))
        XCTAssertTrue(file.isEnabled, "The ZIP is disabled in Files. " + backupState(in: app))
        file.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        if !app.alerts["恢复所选备份？"].waitForExistence(timeout: 3) {
            let choose = filesElement(in: app, timeout: 3) { owner in
                let labels = ["Open", "打开", "打開", "Import", "导入", "匯入", "Done", "完成"]
                return owner.buttons.matching(NSPredicate(format: "label IN[c] %@ OR identifier IN[c] %@", labels, labels)).firstMatch
            }
            if let choose, choose.isEnabled { choose.tap() }
        }
        finishBackupRestore(named: name, checking: ["按间隔备份"], in: app)
    }

    private func launchBackupSettings() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemoTab", "settings"]
        app.launch()
        openBackupSettings(in: app)
        return app
    }

    private func openBackupSettings(in app: XCUIApplication) {
        let link = app.buttons["profile.arrow.triangle.2.circlepath"]
        revealBackupElement(link, in: app)
        link.tap()
        XCTAssertTrue(app.navigationBars["备份与恢复"].waitForExistence(timeout: 15), backupState(in: app))
        XCTAssertFalse(app.buttons["立即同步"].isEnabled)
    }

    @discardableResult
    private func revealBackupElement(_ element: XCUIElement, in app: XCUIApplication, towardBottom: Bool = true) -> CGRect? {
        let list = [app.scrollViews["profile.scroll"], app.collectionViews.firstMatch,
                    app.tables.firstMatch, app.scrollViews.firstMatch]
            .first { $0.exists && !$0.frame.isEmpty }
        let navigation = app.navigationBars.firstMatch
        let status = app.staticTexts["backup.status"]
        let tabs = app.tabBars.firstMatch
        let keyboard = app.keyboards.firstMatch
        let screen = app.frame
        for _ in 0..<16 {
            let bounds = (list?.frame ?? screen).intersection(screen)
            let top = max(bounds.minY, navigation.exists ? navigation.frame.maxY : bounds.minY,
                          status.exists ? status.frame.maxY : bounds.minY) + 6
            let bottom = min(bounds.maxY, tabs.exists ? tabs.frame.minY : bounds.maxY,
                             keyboard.exists ? keyboard.frame.minY : bounds.maxY) - 6
            guard bottom > top else { break }
            let viewport = CGRect(x: bounds.minX, y: top, width: bounds.width, height: bottom - top)
            let limit = min(340, viewport.height * 0.65)
            var distance = towardBottom ? -limit : limit
            if element.exists {
                let row = element.frame
                if !row.isEmpty {
                    let visible = row.intersection(viewport)
                    let margin = min(18, row.height / 2)
                    if !visible.isEmpty, row.midY >= top + margin, row.midY <= bottom - margin {
                        if element.isHittable { return visible }
                        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in element.isHittable }, object: nil)
                        if XCTWaiter.wait(for: [ready], timeout: 2) == .completed { return visible }
                    }
                    distance = max(-limit, min(limit, viewport.midY - row.midY))
                    if abs(distance) < 12 { break }
                }
            }
            // Hold before releasing so the list stops at the measured offset without coasting.
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                dx: viewport.midX - screen.minX, dy: viewport.midY - distance / 2 - screen.minY
            ))
            let end = start.withOffset(CGVector(dx: 0, dy: distance))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        XCTFail("Could not expose \(element). " + backupState(in: app))
        return nil
    }

    private func tapBackupButton(_ button: XCUIElement, in app: XCUIApplication, towardBottom: Bool = true) {
        guard let visible = revealBackupElement(button, in: app, towardBottom: towardBottom) else { return }
        XCTAssertTrue(button.isEnabled, backupState(in: app))
        // Touch the leading label inside the part of the row visible in the Form.
        let frame = button.frame
        button.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
            dx: visible.minX - frame.minX + min(36, visible.width / 2), dy: visible.midY - frame.minY
        )).tap()
    }

    private func setBackupOption(_ name: String, enabled: Bool, in app: XCUIApplication) {
        let toggle = app.switches[name]
        revealBackupElement(toggle, in: app)
        let expected = enabled ? "1" : "0"
        if toggle.value as? String != expected {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        XCTAssertEqual(toggle.value as? String, expected, name)
    }

    private func createLocalBackup(in app: XCUIApplication) throws -> String {
        let save = app.buttons["备份到本机"]
        tapBackupButton(save, in: app, towardBottom: false)
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard save.exists, let name = save.value as? String else { return false }
            return name.hasPrefix("legado-ios-") && name.hasSuffix(".zip")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 45), .completed, backupState(in: app))
        return try XCTUnwrap(save.value as? String)
    }

    private func backupInFiles(named name: String, in app: XCUIApplication) -> XCUIElement? {
        // The provider may shorten long names or hide their extension. The confirmation uses the full name.
        let prefix = String(name.prefix("legado-ios-".count + 19))
        func row(_ owner: XCUIApplication, prefixes: [String]) -> XCUIElement {
            let names = prefixes.map { NSPredicate(format: "label BEGINSWITH %@", $0) }
            let matches = NSCompoundPredicate(orPredicateWithSubpredicates: names)
            let cell = owner.cells.matching(matches).firstMatch
            if cell.exists { return cell }
            return owner.collectionViews.descendants(matching: .any).matching(matches).firstMatch
        }
        let archive: (XCUIApplication) -> XCUIElement = { row($0, prefixes: [prefix]) }
        if let file = filesElement(in: app, timeout: 10, matching: archive) { return file }

        // The initial directory is a provider hint. Files may reopen in Recents or at Locations.
        let browseLabels = ["Browse", "Locations", "浏览", "瀏覽", "位置"]
        if let browse = filesElement(in: app, timeout: 2, matching: { owner in
            owner.buttons.matching(NSPredicate(format: "label IN %@", browseLabels)).firstMatch
        }) { browse.tap() }
        for folders in [["On My iPhone", "我的 iPhone", "我的iPhone"], ["小浣熊阅读", "Legado"], ["Backups"]] {
            if let folder = filesElement(in: app, timeout: 3, matching: { row($0, prefixes: folders) }) { folder.tap() }
        }
        return filesElement(in: app, timeout: 12, matching: archive)
    }

    private func filesElement(in app: XCUIApplication, timeout: TimeInterval,
                              matching query: (XCUIApplication) -> XCUIElement) -> XCUIElement? {
        let filesApp = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        let end = Date().addingTimeInterval(timeout)
        repeat {
            let embedded = query(app)
            if embedded.waitForExistence(timeout: 1), embedded.isHittable { return embedded }
            if filesApp.state == .runningForeground {
                let system = query(filesApp)
                if system.exists && system.isHittable { return system }
            }
        } while Date() < end
        return nil
    }

    private func finishBackupRestore(named name: String, checking options: [String], in app: XCUIApplication) {
        let confirm = app.alerts["恢复所选备份？"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 25), backupState(in: app))
        XCTAssertTrue(confirm.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.exists,
                      "The selected ZIP should be \(name). " + backupState(in: app))
        confirm.buttons["恢复备份"].tap()
        let restored = app.alerts["备份已恢复"]
        XCTAssertTrue(restored.waitForExistence(timeout: 45), backupState(in: app))
        restored.buttons["好"].tap()
        openBackupSettings(in: app)
        for name in options {
            let toggle = app.switches[name]
            revealBackupElement(toggle, in: app)
            XCTAssertEqual(toggle.value as? String, "0", "ZIP should restore \(name)")
        }
    }

    private func backupState(in app: XCUIApplication) -> String {
        attachScreenshot(app)
        let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        let trees = [app.debugDescription] + (files.state == .runningForeground ? [files.debugDescription] : [])
        let attachment = XCTAttachment(string: trees.joined(separator: "\n"))
        attachment.name = "Backup and Files accessibility hierarchy"
        attachment.lifetime = .keepAlways
        add(attachment)
        let lines = trees.flatMap { $0.split(separator: "\n") }
        let messages = lines.filter { $0.contains("操作结果") || $0.contains("失败") || $0.contains("正在") || $0.contains("Alert,") }
        let controls = lines.filter { $0.contains("NavigationBar,") || $0.contains("Button,") || $0.contains("ProgressIndicator,") }
        return (messages.prefix(5) + controls.suffix(18)).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " | ")
    }

    func testCenterTapOpensFontColorPickerBesideFontSize() throws {
        continueAfterFailure = false
        for (mode, theme, hex, defaultHex) in [
            ("0", "preset1", "315C50", "#000000"),
            ("3", "preset2", "285AA2", "#3E3422")
        ] {
            let app = XCUIApplication()
            app.launchArguments = ["-uiDemo", "-uiDemoReader", "-pageAnim", mode, "-themeMode", "1",
                                   "-readerTheme", theme]
            let reader = mode == "3" ? app.collectionViews["reader.continuous"] : app.textViews["reader.text"]
            let picker = app.buttons["reader.textColor"]
            func launchAndOpenMenu() {
                app.launch()
                XCTAssertTrue(reader.waitForExistence(timeout: 25))
                reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                XCTAssertTrue(picker.waitForExistence(timeout: 10))
                XCTAssertTrue(app.buttons["减小字号"].isHittable && app.buttons["增大字号"].isHittable)
                XCTAssertFalse(app.navigationBars["阅读样式"].exists)
            }
            launchAndOpenMenu()
            picker.tap()
            let swatch = app.buttons["reader.textColor.swatch." + hex]
            XCTAssertTrue(swatch.waitForExistence(timeout: 10), app.debugDescription)
            swatch.tap()
            XCTAssertEqual(app.textFields["reader.textColor.hex"].value as? String, "#" + hex)
            app.buttons["reader.textColor.done"].tap()
            XCTAssertTrue(picker.waitForExistence(timeout: 10))
            XCTAssertEqual(picker.value as? String, "#" + hex)
            app.terminate()

            launchAndOpenMenu()
            XCTAssertEqual(picker.value as? String, "#" + hex)
            app.buttons["外观"].tap()
            let reset = app.buttons["reader.resetTextColor"]
            XCTAssertTrue(reset.waitForExistence(timeout: 10) && reset.isEnabled)
            reset.tap()
            XCTAssertEqual(picker.value as? String, defaultHex)
            XCTAssertFalse(reset.isEnabled)
            app.terminate()
        }
    }

    func testLocalLibraryBackupCanExportAndRestoreFromFiles() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "-uiDemoTab", "settings", "-uiDemoOtherSettings"]
        app.launch()
        let entry = app.buttons["本机书库备份"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        app.buttons["导出书库备份"].tap()
        let save = app.buttons.matching(NSPredicate(format: "label IN %@", ["Save", "存储", "保存"])).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        if !save.isEnabled {
            let local = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["我的iPhone", "我的 iPhone", "On My iPhone"])).firstMatch
            XCTAssertTrue(local.waitForExistence(timeout: 5))
            local.tap()
            if !save.isEnabled {
                let folder = app.staticTexts["书源导入测试"].firstMatch
                XCTAssertTrue(folder.waitForExistence(timeout: 5))
                folder.tap()
            }
        }
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.staticTexts["备份已导出"].waitForExistence(timeout: 10))
        app.buttons["选择备份文件"].tap()
        openImportFixtureFolder(in: app)
        let file = app.collectionViews["File View"].cells.matching(NSPredicate(format: "label BEGINSWITH %@", "Reader-Library")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 8))
        XCTAssertTrue(file.isEnabled)
        file.tap()
        let confirm = app.buttons["合并到当前书库"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "书籍 1 本")).firstMatch.exists)
        confirm.tap()
        XCTAssertTrue(app.staticTexts["书库已恢复"].waitForExistence(timeout: 10))
    }

    func testLibrarySearchAndDownloadScreensOpenFromShelf() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "-defaultHomePage", "bookshelf"]
        app.launch()
        let more = app.buttons["更多"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 15))
        more.tap()
        app.buttons["书架正文搜索"].tap()
        XCTAssertTrue(app.navigationBars["书架正文搜索"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.searchFields.firstMatch.exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        more.tap()
        app.buttons["整书离线"].tap()
        XCTAssertTrue(app.navigationBars["整书离线"].waitForExistence(timeout: 8))
        app.buttons["选择要下载的书"].tap()
        XCTAssertTrue(app.navigationBars["选择书籍"].waitForExistence(timeout: 8))
    }

    func testComicImagesLoadInOrderAndFailedImageCanRetry() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "-uiDemoReader", "-uiComicRegression", "-pageAnim", "3", "-themeMode", "1"]
        app.launchEnvironment["COMIC_TEST_BASE_URL"] = "http://127.0.0.1:18089"
        app.launch()
        let reader = app.tables["reader.comic"]
        XCTAssertTrue(reader.waitForExistence(timeout: 20))
        XCTAssertTrue(app.images["reader.comic.image.1"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.textViews["reader.text"].exists)
        attachScreenshot(app)
        reader.swipeUp()
        let retry = app.buttons["reader.comic.retry.2"]
        for _ in 0..<4 where !retry.isHittable { reader.swipeUp() }
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertTrue(retry.isHittable)
        retry.tap()
        XCTAssertTrue(app.images["reader.comic.image.2"].waitForExistence(timeout: 15))
        attachScreenshot(app)
        XCTAssertFalse(retry.exists)
        reader.swipeUp()
        XCTAssertTrue(app.images["reader.comic.image.3"].waitForExistence(timeout: 15))
        let third = app.images["reader.comic.image.3"]
        XCTAssertGreaterThan(third.frame.height, third.frame.width * 2)
        attachScreenshot(app)
        app.buttons["下一章"].tap()
        XCTAssertTrue(app.images["reader.comic.image.1"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["上一章"].isEnabled)
        app.buttons["上一章"].tap()
        XCTAssertTrue(app.images["reader.comic.image.1"].waitForExistence(timeout: 15))
        app.terminate()
    }

    func testResegmentationCanBeToggledInPagedAndContinuousReaders() throws {
        continueAfterFailure = false
        for mode in ["0", "3"] {
            let app = XCUIApplication()
            app.launchArguments = ["-uiDemo", "-uiDemoReader", "-pageAnim", mode, "-themeMode", "1"]
            app.launch()
            let reader = mode == "3" ? app.collectionViews["reader.continuous"] : app.textViews["reader.text"]
            XCTAssertTrue(reader.waitForExistence(timeout: 20))
            reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
            XCTAssertTrue(app.buttons["设置"].waitForExistence(timeout: 5))
            app.buttons["设置"].tap()
            let toggle = app.switches["readerResegmentToggle"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            let original = toggle.value as? String
            print("[ResegmentToggle] \(toggle.debugDescription)")
            attachScreenshot(app)
            // SwiftUI exposes the complete Form row as a switch. Its center
            // can be empty row space; target the visible switch control.
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            let changed = expectation(for: NSPredicate { _, _ in toggle.value as? String != original }, evaluatedWith: nil)
            wait(for: [changed], timeout: 5)
            XCTAssertNotEqual(toggle.value as? String, original)
            app.buttons["完成"].tap()
            XCTAssertTrue(reader.waitForExistence(timeout: 10))
            reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
            XCTAssertTrue(app.buttons["设置"].waitForExistence(timeout: 5))
            app.buttons["设置"].tap()
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            XCTAssertNotEqual(toggle.value as? String, original)
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            let restored = expectation(for: NSPredicate { _, _ in toggle.value as? String == original }, evaluatedWith: nil)
            wait(for: [restored], timeout: 5)
            XCTAssertEqual(toggle.value as? String, original)
            app.buttons["完成"].tap()
            app.terminate()
        }
    }

    func testBackgroundSwitchRestoresPresetWithoutDeletingPhoto() throws {
        try exerciseBackgroundSwitch(readingMode: "0")
    }

    func testScrollBackgroundSwitchRestoresPresetWithoutDeletingPhoto() throws {
        try exerciseBackgroundSwitch(readingMode: "3")
    }

    private func exerciseBackgroundSwitch(readingMode: String) throws {
        continueAfterFailure = false
        let app = launchAppearance(readingMode: readingMode)
        let choose = app.buttons["选择背景图片"]
        scrollToAppearanceElement(choose, in: app)
        app.buttons["微信读书"].tap()
        choose.tap()
        let photo = app.images["PXGGridLayout-Info"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "取消"])).firstMatch
        let dismissed = expectation(for: NSPredicate { _, _ in !cancel.exists }, evaluatedWith: nil)
        wait(for: [dismissed], timeout: 15)
        let useBackground = app.switches["使用背景图片"]
        scrollToAppearanceElement(useBackground, in: app)
        XCTAssertEqual(useBackground.value as? String, "1")
        app.buttons["完成"].tap()
        let imageColor = try backgroundRGB(in: app)

        func openAppearance() {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            app.buttons["外观"].tap()
            XCTAssertTrue(app.navigationBars["阅读样式"].waitForExistence(timeout: 5))
            scrollToAppearanceElement(useBackground, in: app)
        }
        openAppearance()
        attachScreenshot(app)
        app.coordinate(withNormalizedOffset: CGVector(
            dx: 0.25, dy: useBackground.frame.midY / app.frame.height
        )).tap()
        XCTAssertEqual(useBackground.value as? String, "0")
        XCTAssertTrue(app.buttons["删除背景图片"].exists)
        app.buttons["完成"].tap()
        XCTAssertEqual(try backgroundRGB(in: app), [192, 237, 198])

        openAppearance()
        useBackground.tap()
        XCTAssertEqual(useBackground.value as? String, "1")
        app.buttons["完成"].tap()
        XCTAssertEqual(try backgroundRGB(in: app), imageColor)

        openAppearance()
        app.buttons["预设2"].tap()
        XCTAssertEqual(useBackground.value as? String, "0")
        app.buttons["完成"].tap()
        XCTAssertEqual(try backgroundRGB(in: app), [221, 192, 144])
    }

    private func backgroundRGB(in app: XCUIApplication) throws -> [Int] {
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let pixel = try XCTUnwrap(image.cropping(to: CGRect(
            x: image.width / 50, y: image.height * 28 / 100, width: 1, height: 1
        )))
        var bytes = [UInt8](repeating: 0, count: 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ))
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return bytes.prefix(3).map(Int.init)
    }

    func testBackgroundPickerCanBeOpenedRepeatedly() throws {
        continueAfterFailure = false
        let app = launchAppearance()
        for _ in 0..<3 {
            let choose = app.buttons["选择背景图片"]
            scrollToAppearanceElement(choose, in: app)
            choose.tap()
            let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "取消"])).firstMatch
            XCTAssertTrue(cancel.waitForExistence(timeout: 10))
            cancel.tap()
            XCTAssertTrue(app.navigationBars["阅读样式"].waitForExistence(timeout: 5))
        }
    }

    func testBackgroundPhotoCanBeSelectedAndReplaced() throws {
        try exerciseBackgroundPhotoSelection(usesLegacyUI: false)
    }

    func testLegacyBackgroundPhotoCanBeSelectedAndReplaced() throws {
        try exerciseBackgroundPhotoSelection(usesLegacyUI: true)
    }

    private func exerciseBackgroundPhotoSelection(usesLegacyUI: Bool) throws {
        continueAfterFailure = false
        let app = launchAppearance(usesLegacyUI: usesLegacyUI)
        for _ in 0..<2 {
            let choose = app.buttons["选择背景图片"]
            scrollToAppearanceElement(choose, in: app)
            choose.tap()
            let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "取消"])).firstMatch
            XCTAssertTrue(cancel.waitForExistence(timeout: 10))
            let photo = app.images["PXGGridLayout-Info"].firstMatch
            XCTAssertTrue(photo.waitForExistence(timeout: 5), "Seed a demo image with simctl addmedia before running this test")
            photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let dismissed = expectation(for: NSPredicate { _, _ in !cancel.exists }, evaluatedWith: nil)
            wait(for: [dismissed], timeout: 15)
            XCTAssertTrue(app.navigationBars["阅读样式"].waitForExistence(timeout: 15))
            let useBackground = app.switches["使用背景图片"]
            scrollToAppearanceElement(useBackground, in: app)
            XCTAssertEqual(useBackground.value as? String, "1")
        }
    }

    func testFontPickerCanBePresentedAboveAppearanceAndReopened() throws {
        continueAfterFailure = false
        let app = launchAppearance()
        for _ in 0..<2 {
            let choose = app.buttons.matching(NSPredicate(format: "label IN %@", ["选择字体文件", "更换字体文件"])).firstMatch
            scrollToAppearanceElement(choose, in: app)
            XCTAssertTrue(app.staticTexts["段落缩进"].exists)
            choose.tap()
            let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "取消"])).firstMatch
            let pickerAppeared = cancel.waitForExistence(timeout: 10)
            if !pickerAppeared { print(app.debugDescription); attachScreenshot(app) }
            XCTAssertTrue(pickerAppeared)
            cancel.tap()
            XCTAssertTrue(app.navigationBars["阅读样式"].waitForExistence(timeout: 5))
        }
    }

    func testReadingStyleOffersTextColorInTheReader() {
        continueAfterFailure = false
        let app = launchAppearance()
        let picker = app.descendants(matching: .any).matching(identifier: "reader.textColor").firstMatch
        scrollToAppearanceElement(picker, in: app)
        XCTAssertTrue(picker.isEnabled)
        let reset = app.buttons["reader.resetTextColor"]
        for _ in 0..<3 where !reset.exists { app.swipeUp() }
        XCTAssertTrue(reset.exists)
    }

    func testFontPickerInstallsSelectedTrueTypeFile() {
        continueAfterFailure = false
        let app = launchAppearance()
        let choose = app.buttons.matching(NSPredicate(format: "label IN %@", ["选择字体文件", "更换字体文件"])).firstMatch
        scrollToAppearanceElement(choose, in: app)
        if choose.label == "更换字体文件" {
            let reset = app.buttons["恢复默认字体"]
            scrollToAppearanceElement(reset, in: app)
            reset.tap()
        }
        XCTAssertEqual(choose.label, "选择字体文件")
        choose.tap()
        openImportFixtureFolder(in: app)
        let font = importFixtureItem("Reader-Test", in: app)
        XCTAssertTrue(font.waitForExistence(timeout: 5))
        XCTAssertTrue(font.isEnabled)
        font.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        let open = app.buttons.matching(NSPredicate(format: "label IN %@", ["Open", "打开", "Import", "导入"])).firstMatch
        if open.waitForExistence(timeout: 3) {
            XCTAssertTrue(open.isEnabled)
            open.tap()
        }
        XCTAssertTrue(app.buttons["更换字体文件"].waitForExistence(timeout: 10), app.debugDescription)
        let installed = app.staticTexts["Reader-Test.ttf"]
        scrollToAppearanceElement(installed, in: app)
        XCTAssertTrue(installed.isHittable)

        // Selecting a non-font file must report a clear error without clearing the installed font.
        scrollToAppearanceElement(choose, in: app)
        choose.tap()
        openImportFixtureFolder(in: app)
        let nonFont = app.collectionViews["File View"].cells.matching(
            NSPredicate(format: "label BEGINSWITH %@", "TXT-Book")
        ).firstMatch
        XCTAssertTrue(nonFont.waitForExistence(timeout: 5))
        nonFont.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        if open.waitForExistence(timeout: 3) {
            XCTAssertTrue(open.isEnabled)
            open.tap()
        }
        let errorText = app.staticTexts["所选文件不是有效的字体文件，请选择 .ttf、.otf 或 .ttc 字体文件。"]
        XCTAssertTrue(errorText.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(installed.exists)

        let reset = app.buttons["恢复默认字体"]
        scrollToAppearanceElement(reset, in: app)
        reset.tap()
        XCTAssertEqual(choose.label, "选择字体文件")
    }

    func testBookmarkSelectionSurvivesLeavingAndReenteringReader() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "-pageAnim", "0", "-themeMode", "1", "-textSize", "28"]
        app.launch()
        let book = app.staticTexts["山海入梦来"].firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 20))
        book.tap()
        XCTAssertTrue(app.textViews["reader.text"].waitForExistence(timeout: 20))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let bookmark = app.buttons["书签"]
        XCTAssertTrue(bookmark.waitForExistence(timeout: 5))
        XCTAssertEqual(bookmark.value as? String, "添加当前位置")
        bookmark.tap()
        app.buttons["返回"].tap()
        XCTAssertTrue(book.waitForExistence(timeout: 10))
        book.tap()
        XCTAssertTrue(app.textViews["reader.text"].waitForExistence(timeout: 10))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(bookmark.waitForExistence(timeout: 5))
        XCTAssertEqual(bookmark.value as? String, "已添加")
        app.buttons["更多"].tap()
        app.buttons["书签列表"].tap()
        XCTAssertTrue(app.navigationBars["书签"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["第一章 · 雨夜"].firstMatch.exists)
        app.buttons["关闭"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        bookmark.tap()
        waitForBookmarkValue("添加当前位置", on: bookmark)
        app.buttons["更多"].tap()
        app.buttons["书签列表"].tap()
        XCTAssertTrue(app.staticTexts["本书还没有书签"].waitForExistence(timeout: 5))
    }

    func testRemovingMultipleBookmarksOnOnePageCanBeCancelled() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "-uiDemoReader", "-uiDemoReaderMenu", "-defaultHomePage", "bookshelf",
                               "-pageAnim", "0", "-textSize", "12", "-lineSpacingExtra", "0", "-paragraphSpacing", "0"]
        app.launch()
        let bookmark = app.buttons["书签"]
        XCTAssertTrue(bookmark.waitForExistence(timeout: 10))
        XCTAssertEqual(bookmark.value as? String, "已添加")
        bookmark.tap()
        let remove = app.buttons["移除这些书签"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        app.buttons["取消"].tap()
        XCTAssertEqual(bookmark.value as? String, "已添加")
        bookmark.tap()
        remove.tap()
        waitForBookmarkValue("添加当前位置", on: bookmark)
    }

    func testBookmarkOpensAtSamePageAndHeightAsBookshelf() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "-defaultHomePage", "bookshelf", "-pageAnim", "0",
                               "-tipFooterRight", "4", "-textSize", "20"]
        app.launch()
        app.buttons["更多"].firstMatch.tap()
        app.buttons["本地书"].tap()
        openImportFixtureFolder(in: app)
        let file = app.collectionViews["File View"].cells.matching(NSPredicate(format: "label BEGINSWITH %@", "TXT-Paging")).firstMatch
        file.tap()
        app.buttons.matching(NSPredicate(format: "label IN %@", ["Open", "打开", "Import", "导入"])).firstMatch.tap()
        app.navigationBars["导入本地书"].buttons["导入"].tap()
        let book = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "TXT-Paging")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 10))
        book.tap()
        let body = app.textViews["reader.text"]
        XCTAssertTrue(body.waitForExistence(timeout: 10))
        body.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        let secondPage = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "2/[0-9]+")).firstMatch
        XCTAssertTrue(secondPage.waitForExistence(timeout: 5))
        let shelfTop = body.frame.minY
        let center = CGVector(dx: 0.5, dy: 0.5)
        body.coordinate(withNormalizedOffset: center).tap()
        let bookmark = app.buttons["书签"]
        bookmark.tap()
        app.buttons["返回"].tap()
        app.tabBars.buttons["我的"].tap()
        app.buttons["profile.bookmark"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "通向岸边的小路")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        row.tap()
        XCTAssertTrue(secondPage.waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars.firstMatch.exists)
        XCTAssertEqual(body.frame.minY, shelfTop, accuracy: 1)
        body.coordinate(withNormalizedOffset: center).tap()
        XCTAssertEqual(bookmark.value as? String, "已添加")
        bookmark.tap()
        waitForBookmarkValue("添加当前位置", on: bookmark)
        app.buttons["返回"].tap()
        XCTAssertTrue(app.navigationBars["书签"].waitForExistence(timeout: 5))
        XCTAssertFalse(row.exists)
    }

    private func waitForBookmarkValue(_ value: String, on button: XCUIElement) {
        expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: button)
        waitForExpectations(timeout: 5)
    }

    private func launchAppearance(readingMode: String = "0", usesLegacyUI: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "-uiDemoReader", "-uiDemoReaderStyle", "-pageAnim", readingMode, "-themeMode", "1"]
        if usesLegacyUI { app.launchArguments.append("-uiLegacyCompatibility") }
        app.launch()
        XCTAssertTrue(app.navigationBars["阅读样式"].waitForExistence(timeout: 20))
        return app
    }

    private func scrollToAppearanceElement(_ element: XCUIElement, in app: XCUIApplication) {
        // Partly visible rows can be hittable while their center is inside
        // the home-indicator area, where a tap does not activate the button.
        let safeBottom = app.frame.maxY - 60
        for _ in 0..<12 {
            if element.exists && element.isHittable && element.frame.maxY <= safeBottom { return }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(element.exists && element.isHittable && element.frame.maxY <= safeBottom)
    }

    func testFailedChaptersAllowRetryMenuAndSourceSwitchInBothReadingModes() throws {
        try exerciseFailedChapters(partial: false)
    }

    func testPartialChaptersAllowRetryMenuAndSourceSwitchInBothReadingModes() throws {
        try exerciseFailedChapters(partial: true)
    }

    private func exerciseFailedChapters(partial: Bool) throws {
        continueAfterFailure = false
        for mode in ["3", "0"] {
            let app = XCUIApplication()
            app.launchArguments = ["-uiDemo", "-uiDemoReader", "-uiReaderFailure", "-pageAnim", mode, "-themeMode", "0"]
            if partial { app.launchArguments += ["-uiReaderPartialFailure"] }
            app.launch()
            let retry = app.buttons["reader.retryChapter"]
            XCTAssertTrue(retry.waitForExistence(timeout: 20))
            retry.tap()
            XCTAssertTrue(app.buttons["reader.failureChangeSource"].waitForExistence(timeout: 10))
            app.buttons["reader.failureChangeSource"].tap()
            XCTAssertTrue(app.navigationBars["为《长夜里的灯》换源"].waitForExistence(timeout: 10))
            app.buttons["取消"].tap()
            XCTAssertTrue(retry.waitForExistence(timeout: 10))
            if mode == "3" {
                app.collectionViews["reader.continuous"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
            } else {
                app.buttons["reader.failureMenu"].tap()
            }
            let changeSource = app.buttons["reader.changeSource"]
            XCTAssertTrue(changeSource.waitForExistence(timeout: 5))
            changeSource.tap()
            XCTAssertTrue(app.navigationBars["为《长夜里的灯》换源"].waitForExistence(timeout: 10))
            attachScreenshot(app)
            app.terminate()
        }
    }

    func testPagedReadingReportsPageCountAndTurnsWithinTheSameChapter() throws {
        try exercisePagedReading(mode: "4", fontSize: "28")
    }

    func testLargeFontPagedReadingKeepsWholeLinesWhenTurningPages() throws {
        try exercisePagedReading(mode: "0", fontSize: "40")
    }

    func testCoverDragCancelsShortMovementAndTurnsInBothDirections() {
        let (app, body, page) = launchPagedReader(mode: "0", fontSize: "28", extraArguments: [
            "-headerMode", "1", "-tipHeaderLeft", "7", "-footerMode", "0"
        ])
        let chapter = body.value as? String
        let header = app.staticTexts["长夜里的灯"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        let bodyFrame = body.frame
        let headerY = header.frame.midY
        let footerY = page.frame.midY
        XCTAssertLessThan(headerY, bodyFrame.minY)
        XCTAssertGreaterThan(footerY, bodyFrame.maxY)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func drag(from startX: CGFloat, to endX: CGFloat, at y: CGFloat, expectedPage: Int) {
            func point(_ x: CGFloat) -> XCUICoordinate {
                origin.withOffset(CGVector(dx: bodyFrame.minX + x * bodyFrame.width - app.frame.minX,
                                           dy: y - app.frame.minY))
            }
            let start = point(startX)
            let end = point(endX)
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
            let settled = expectation(for: NSPredicate(format: "label BEGINSWITH %@", "\(expectedPage)/"),
                                      evaluatedWith: page)
            wait(for: [settled], timeout: 5)
            XCTAssertEqual(body.value as? String, chapter)
            XCTAssertFalse(app.buttons["目录"].exists)
        }
        drag(from: 0.75, to: 0.65, at: bodyFrame.midY, expectedPage: 1)
        drag(from: 0.85, to: 0.15, at: bodyFrame.midY, expectedPage: 2)
        drag(from: 0.15, to: 0.85, at: bodyFrame.midY, expectedPage: 1)
        drag(from: 0.85, to: 0.15, at: headerY, expectedPage: 2)
        drag(from: 0.15, to: 0.85, at: footerY, expectedPage: 1)
    }

    func testAnimatedPageDragsCanCancelAndTurnInBothDirections() {
        continueAfterFailure = false
        let app = XCUIApplication()
        for mode in ["0", "1", "2"] {
            app.launchArguments = ["-uiDemo", "-uiDemoReader", "-uiScrollRegression", "-pageAnim", mode,
                                   "-themeMode", "1", "-tipFooterRight", "4", "-textSize", "28"]
            app.launch()
            let body = app.textViews["reader.text"]
            XCTAssertTrue(body.waitForExistence(timeout: 10))
            let page = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+/[0-9]+")).firstMatch
            func waitForPage(_ number: Int) {
                let predicate = NSPredicate(format: "label BEGINSWITH %@", "\(number)/")
                expectation(for: predicate, evaluatedWith: page)
                waitForExpectations(timeout: 5)
            }
            waitForPage(1)
            let start = body.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.78))
            let short = body.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.76))
            let across = body.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.65))
            start.press(forDuration: 0.12, thenDragTo: short, withVelocity: .slow, thenHoldForDuration: 0.3)
            waitForPage(1)
            start.press(forDuration: 0.12, thenDragTo: across, withVelocity: .slow, thenHoldForDuration: 0.6)
            waitForPage(2)
            body.swipeRight()
            waitForPage(1)
            app.terminate()
        }
    }

    func testCurlDragOpensAdjacentChaptersAtTheirFirstAndLastPages() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "-uiDemoReader", "-uiScrollRegression", "-pageAnim", "2",
                               "-themeMode", "1", "-titleMode", "0", "-tipFooterRight", "4", "-textSize", "28"]
        app.launch()
        let body = app.textViews["reader.text"]
        XCTAssertTrue(body.waitForExistence(timeout: 15))
        let footer = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+/[0-9]+")).firstMatch
        func waitForPage(_ number: Int) {
            expectation(for: NSPredicate(format: "label BEGINSWITH %@", "\(number)/"), evaluatedWith: footer)
            waitForExpectations(timeout: 5)
        }
        waitForPage(1)
        let initialChapter = try XCTUnwrap(body.value as? String)
        let last = try XCTUnwrap(footer.label.split(separator: "/").last.flatMap { Int($0) })
        XCTAssertGreaterThan(last, 1)
        for number in 2...last {
            body.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
            waitForPage(number)
        }
        body.swipeLeft()
        waitForPage(1)
        XCTAssertNotEqual(body.value as? String, initialChapter)
        body.swipeRight()
        waitForPage(last)
        XCTAssertEqual(body.value as? String, initialChapter)
    }

    func testCoverTapAcrossChapterBoundaryShowsHeadingOnFirstPage() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "-uiDemoTab", "settings", "-uiDemoFiles",
                               "-pageAnim", "0", "-themeMode", "1", "-titleMode", "0", "-tipFooterRight", "4", "-textSize", "20",
                               "-clickActionMiddleLeft", "2", "-clickActionMiddleRight", "1"]
        app.launch()
        app.navigationBars["文件管理"].buttons["更多"].tap()
        app.buttons["导入 TXT / EPUB"].firstMatch.tap()
        let browse = app.tabBars.buttons.matching(NSPredicate(format: "label IN %@", ["Browse", "浏览"])).firstMatch
        if browse.exists && !browse.isSelected { browse.tap() }
        openImportFixtureFolder(in: app)
        func importState() -> String {
            let tree = app.debugDescription.split(separator: "\n")
            let status = tree.filter { $0.contains("TXT-Paging") || $0.contains("Alert,") ||
                $0.contains("NavigationBar,") || $0.contains("文件操作失败") }
            let buttons = tree.filter { $0.contains("Button,") && $0.contains("label:") }.suffix(10)
            return (Array(status) + buttons).joined(separator: " | ")
        }
        let file = importFixtureItem("TXT-Paging", in: app)
        XCTAssertTrue(file.waitForExistence(timeout: 15) && file.isEnabled, importState())
        file.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        let open = app.buttons.matching(NSPredicate(
            format: "label IN %@ OR identifier IN %@",
            ["Open", "打开", "Import", "导入", "Done", "完成"], ["OpenButton", "ImportButton"]
        )).firstMatch
        let shelf = app.tabBars.buttons["书架"]
        let selected = expectation(for: NSPredicate { _, _ in
            (open.isHittable && open.isEnabled) || (!file.exists && shelf.isHittable)
        }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 20), .completed, importState())
        if open.isHittable && open.isEnabled { open.tap() }

        // File management adds the selected book to the shelf asynchronously.
        // Open the real shelf item after Files has dismissed.
        let failure = app.alerts["文件操作失败"]
        let dismissed = expectation(for: NSPredicate { _, _ in
            failure.exists || (!open.isHittable && shelf.isHittable)
        }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 20), .completed, importState())
        XCTAssertFalse(failure.exists, failure.debugDescription)
        shelf.tap()
        let title = NSPredicate(format: "label CONTAINS %@", "TXT-Paging")
        let book = app.buttons.matching(title).firstMatch
        let name = app.staticTexts.matching(title).firstMatch
        _ = book.waitForExistence(timeout: 5)
        for _ in 0..<6 where !book.isHittable && !name.isHittable { app.swipeUp() }
        let target = book.isHittable ? book : name
        XCTAssertTrue(target.isHittable, "Imported book missing from bookshelf. \(importState())")
        target.tap()
        let body = app.textViews["reader.text"]
        XCTAssertTrue(body.waitForExistence(timeout: 20))
        let footer = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+/[0-9]+")).firstMatch
        XCTAssertTrue(footer.waitForExistence(timeout: 5))
        let next = body.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        let previous = body.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        func waitForPage(_ number: Int, chapter: String) {
            let title = chapter.filter { !$0.isWhitespace }
            let ready = expectation(for: NSPredicate { _, _ in
                guard footer.exists, let document = body.value as? String else { return false }
                let pages = footer.label.split(separator: "/").compactMap { Int($0) }
                return pages.count == 2 && pages[0] == number && pages[1] > 1
                    && document.filter { !$0.isWhitespace }.contains(title)
            }, evaluatedWith: nil)
            wait(for: [ready], timeout: 10)
        }
        func checkVisibleText(_ text: String, region: CGRect) throws {
            let screenshot = try XCTUnwrap(body.screenshot().image.cgImage)
            let request = VNRecognizeTextRequest()
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.regionOfInterest = region
            try VNImageRequestHandler(cgImage: screenshot).perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            XCTAssertTrue(lines.joined().filter { !$0.isWhitespace }.contains(text), lines.description)
        }
        let first = "第一章 雨夜"
        let second = "第二章 灯塔"
        let headingRegion = CGRect(x: 0, y: 0.75, width: 1, height: 0.25)
        waitForPage(1, chapter: first)
        let firstTotal = try XCTUnwrap(footer.label.split(separator: "/").last.flatMap { Int($0) })
        for number in 2...firstTotal {
            next.tap()
            waitForPage(number, chapter: first)
        }
        next.tap()
        waitForPage(1, chapter: second)
        let secondTotal = try XCTUnwrap(footer.label.split(separator: "/").last.flatMap { Int($0) })
        XCTAssertGreaterThan(secondTotal, firstTotal)
        try checkVisibleText("第二章灯塔", region: headingRegion)
        previous.tap()
        waitForPage(firstTotal, chapter: first)
        XCTAssertEqual(footer.label, "\(firstTotal)/\(firstTotal)")
        try checkVisibleText("RAINEND", region: CGRect(x: 0, y: 0, width: 1, height: 1))
        next.tap()
        waitForPage(1, chapter: second)
        try checkVisibleText("第二章灯塔", region: headingRegion)
        next.tap()
        waitForPage(2, chapter: second)
        body.swipeRight()
        waitForPage(1, chapter: second)
        try checkVisibleText("第二章灯塔", region: headingRegion)
    }

    private func launchPagedReader(mode: String, fontSize: String,
                                   extraArguments: [String] = []) -> (XCUIApplication, XCUIElement, XCUIElement) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "-uiDemoReader", "-uiScrollRegression", "-uiPagingDiagnostics", "-pageAnim", mode, "-themeMode", "1", "-tipFooterRight", "6", "-textSize", fontSize]
        app.launchArguments += extraArguments
        app.launch()
        let body = app.textViews["reader.text"]
        XCTAssertTrue(body.waitForExistence(timeout: 20))
        let page = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+/[0-9]+.*")).firstMatch
        let ready = expectation(for: NSPredicate { _, _ in
            print("[PagedReader] \(body.label) footer=\(page.label)")
            let total = page.label.split(separator: "/").last?.split(separator: " ").first.flatMap { Int($0) } ?? 0
            return page.exists && page.label.hasPrefix("1/") && total > 1
        }, evaluatedWith: nil)
        wait(for: [ready], timeout: 10)
        return (app, body, page)
    }

    private func exercisePagedReading(mode: String, fontSize: String) throws {
        let (app, body, page) = launchPagedReader(mode: mode, fontSize: fontSize)
        let chapter = body.value as? String
        let viewport = body.frame
        attachScreenshot(app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        let next = expectation(for: NSPredicate { _, _ in page.label.hasPrefix("2/") }, evaluatedWith: nil)
        wait(for: [next], timeout: 5)
        print("[PagedReader second] \(body.label) frame=\(body.frame)")
        XCTAssertEqual(body.frame.minY, viewport.minY, accuracy: 0.5)
        XCTAssertEqual(body.frame.height, viewport.height, accuracy: 0.5)
        XCTAssertEqual(body.value as? String, chapter)
        attachScreenshot(app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        let previous = expectation(for: NSPredicate { _, _ in page.label.hasPrefix("1/") }, evaluatedWith: nil)
        wait(for: [previous], timeout: 5)
        XCTAssertEqual(body.value as? String, chapter)
        attachScreenshot(app)
    }

    func testDirectoryKeepsCurrentPageAndSliderJumpsToLastChapter() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "-uiDemoReader", "-uiScrollRegression", "-pageAnim", "0",
                               "-themeMode", "1", "-tipFooterRight", "6", "-textSize", "24"]
        app.launch()
        let body = app.textViews["reader.text"]
        XCTAssertTrue(body.waitForExistence(timeout: 20))
        let pageTwo = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "2/")).firstMatch
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        XCTAssertTrue(pageTwo.waitForExistence(timeout: 5))
        func showMenu() { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        showMenu()
        app.buttons["目录"].tap()
        let currentRow = app.buttons["reader.toc.20"]
        XCTAssertTrue(currentRow.waitForExistence(timeout: 5))
        XCTAssertTrue(currentRow.isHittable)
        XCTAssertFalse(currentRow.label.contains("本章"))
        XCTAssertLessThan(app.navigationBars["目录"].frame.minY, app.frame.height * 0.12)
        attachScreenshot(app)
        app.buttons["倒序"].tap()
        XCTAssertTrue(currentRow.isHittable)
        currentRow.tap()
        XCTAssertTrue(pageTwo.exists)

        showMenu()
        let slider = app.sliders["reader.chapterSlider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.adjust(toNormalizedSliderPosition: 1)
        let moved = expectation(for: NSPredicate { _, _ in
            (body.value as? String ?? "").contains("第80章")
        }, evaluatedWith: nil)
        wait(for: [moved], timeout: 10)
        XCTAssertTrue(slider.isHittable)
        XCTAssertFalse(app.buttons["reader.returnToPosition"].exists)
        attachScreenshot(app)
    }

    func testDraggingChapterSliderLoadsTheReleasedChapterInBothReadingModes() {
        continueAfterFailure = false
        for mode in ["0", "3"] {
            let app = XCUIApplication()
            app.launchArguments = ["-uiDemo", "-uiDemoReader", "-uiDemoReaderMenu", "-pageAnim", mode, "-themeMode", "1"]
            app.launch()
            let slider = app.sliders["reader.chapterSlider"]
            XCTAssertTrue(slider.waitForExistence(timeout: 15))
            let reader = mode == "3" ? app.collectionViews["reader.continuous"] : app.textViews["reader.text"]
            func drag(from start: CGFloat, to end: CGFloat, chapter: Int, title: String) {
                let thumb = slider.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
                let target = slider.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5))
                thumb.press(forDuration: 0.1, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0)
                let expected = mode == "3" ? "chapter=\(chapter - 1) " : title
                let loaded = expectation(for: NSPredicate(format: "value CONTAINS %@", expected), evaluatedWith: reader)
                wait(for: [loaded], timeout: 10)
            }
            drag(from: 0.05, to: 0.5, chapter: 3, title: "第三章 · 潮声")
            drag(from: 0.5, to: 0.05, chapter: 1, title: "第一章 · 雨夜")
            drag(from: 0.75, to: 0.98, chapter: 5, title: "第五章 · 天明")
            app.terminate()
        }
    }

    func testPagedReadingChapterNavigationDirectorySearchAndSettings() throws {
        try exerciseChapterNavigationAndSettings(usesLegacyUI: false)
    }

    func testLegacyReadingChapterNavigationDirectorySearchAndPhotoPicker() throws {
        try exerciseChapterNavigationAndSettings(usesLegacyUI: true)
    }

    private func exerciseChapterNavigationAndSettings(usesLegacyUI: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "-uiDemoReader", "-pageAnim", "0", "-themeMode", "1"]
        if usesLegacyUI { app.launchArguments.append("-uiLegacyCompatibility") }
        app.launch()
        let body = app.textViews["reader.text"]
        XCTAssertTrue(body.waitForExistence(timeout: 20))
        func waitForChapter(_ title: String) {
            let ready = expectation(for: NSPredicate { _, _ in
                (body.value as? String ?? "").contains(title)
            }, evaluatedWith: nil)
            wait(for: [ready], timeout: 15)
        }
        func showMenu() {
            if !app.buttons["目录"].exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            XCTAssertTrue(app.buttons["目录"].waitForExistence(timeout: 5))
        }
        waitForChapter("第一章 · 雨夜")
        showMenu()
        XCTAssertFalse(app.buttons["上一章"].isEnabled)
        app.buttons["下一章"].tap()
        waitForChapter("第二章 · 灯塔")
        showMenu()
        app.buttons["上一章"].tap()
        waitForChapter("第一章 · 雨夜")

        showMenu()
        app.buttons["目录"].tap()
        XCTAssertTrue(app.navigationBars["目录"].waitForExistence(timeout: 5))
        let chapterSearch = app.searchFields["搜索章节"]
        chapterSearch.tap()
        chapterSearch.typeText("天明")
        app.staticTexts["第五章 · 天明"].tap()
        waitForChapter("第五章 · 天明")
        showMenu()
        XCTAssertFalse(app.buttons["下一章"].isEnabled)

        app.buttons["更多"].tap()
        app.buttons["搜索正文"].tap()
        XCTAssertTrue(app.navigationBars["正文搜索"].waitForExistence(timeout: 5))
        let contentSearch = app.searchFields["搜索本章"]
        contentSearch.tap()
        contentSearch.typeText("灯塔")
        let match = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "林深推开阁楼的窗")).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        match.tap()
        XCTAssertFalse(app.navigationBars["正文搜索"].exists)

        showMenu()
        app.buttons["书签"].tap()
        app.buttons["更多"].tap()
        app.buttons["书签列表"].tap()
        XCTAssertTrue(app.navigationBars["书签"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["第五章 · 天明"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["关闭"].tap()

        showMenu()
        app.buttons["外观"].tap()
        XCTAssertTrue(app.navigationBars["阅读样式"].waitForExistence(timeout: 5))
        if usesLegacyUI {
            app.buttons["选择背景图片"].tap()
            let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "取消"])).firstMatch
            XCTAssertTrue(cancel.waitForExistence(timeout: 10))
            cancel.tap()
            XCTAssertTrue(app.navigationBars["阅读样式"].waitForExistence(timeout: 5))
        }
        app.buttons["完成"].tap()
        showMenu()
        app.buttons["设置"].tap()
        XCTAssertTrue(app.navigationBars["阅读设置"].waitForExistence(timeout: 5))
        app.buttons["完成"].tap()
        waitForChapter("第五章 · 天明")
        attachScreenshot(app)
    }

    func testContinuousDirectoryJumpsToSelectedChapter() throws {
        let (app, reader) = launchReader(shortChapters: false)
        let start = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.72))
        let end = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.40))
        start.press(forDuration: 0.15, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        func showMenu() { reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        showMenu()
        let origin = try value("position", in: reader)
        XCTAssertGreaterThan(origin, 0)
        app.buttons["目录"].tap()
        let search = app.searchFields["搜索章节"]
        search.tap()
        search.typeText("70")
        let target = app.buttons["reader.toc.69"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
        let moved = expectation(for: NSPredicate { _, _ in
            (reader.value as? String ?? "").contains("chapter=69 ")
        }, evaluatedWith: nil)
        wait(for: [moved], timeout: 10)
        showMenu()
        XCTAssertTrue(app.buttons["目录"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["reader.returnToPosition"].exists)
    }

    func testForwardAndReverseFlicksKeepMomentumAcrossChapterInsertion() throws {
        let (app, reader) = launchReader(shortChapters: false)
        let initial = try value("chapter", in: reader)
        for _ in 0..<6 { flick(reader, forward: true) }
        let forward = try value("chapter", in: reader)
        XCTAssertGreaterThan(forward, initial + 2)
        for _ in 0..<6 { flick(reader, forward: false) }
        XCTAssertLessThan(try value("chapter", in: reader), forward)
        XCTAssertGreaterThan(try value("decelInsertions", in: reader), 0)
        XCTAssertGreaterThan(try value("continued", in: reader), 0)
        XCTAssertEqual(try value("interrupted", in: reader), 0)
        attachScreenshot(app)
    }

    func testManyShortChaptersFlowPastTheInitialWindow() throws {
        let (app, reader) = launchReader(shortChapters: true)
        let initial = try value("chapter", in: reader)
        for _ in 0..<4 { flick(reader, forward: true) }
        let forward = try value("chapter", in: reader)
        XCTAssertGreaterThan(forward, initial + 5)
        for _ in 0..<4 { flick(reader, forward: false) }
        XCTAssertLessThan(try value("chapter", in: reader), forward)
        XCTAssertEqual(try value("interrupted", in: reader), 0)
        attachScreenshot(app)
    }

    private func launchReader(shortChapters: Bool) -> (XCUIApplication, XCUIElement) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "-uiDemoReader", "-uiScrollRegression", "-pageAnim", "3", "-themeMode", "0"]
        if shortChapters { app.launchArguments.append("-uiShortChapters") }
        app.launch()
        let reader = app.collectionViews["reader.continuous"]
        XCTAssertTrue(reader.waitForExistence(timeout: 20))
        var lastInitialState = "<not reported>"
        let ready = expectation(for: NSPredicate { _, _ in
            let text = reader.value as? String ?? "<missing>"
            if text != lastInitialState {
                print("[ContinuousReaderInitial] \(text)")
                lastInitialState = text
            }
            return text.contains("chapter=20 ") && !text.contains("chapters=1 ")
        }, evaluatedWith: nil)
        wait(for: [ready], timeout: 20)
        return (app, reader)
    }

    private func flick(_ reader: XCUIElement, forward: Bool) {
        let start = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: forward ? 0.8 : 0.2))
        let end = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: forward ? 0.2 : 0.8))
        start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }

    private func value(_ name: String, in reader: XCUIElement) throws -> Int {
        let fields = (reader.value as? String ?? "").split(separator: " ")
        let field = try XCTUnwrap(fields.first { $0.hasPrefix(name + "=") })
        let value = try XCTUnwrap(Int(field.dropFirst(name.count + 1)))
        print("[ContinuousReader] \(reader.value ?? "")")
        return value
    }

    private func attachScreenshot(_ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

extension ReaderScrollGestureTests {
    @objc func testWebDAVSyncShowsUploadedZIPInRemoteHistory() throws {
        let port = try XCTUnwrap(ProcessInfo.processInfo.environment["LEGADO_TEST_DAV_PORT"],
                                 "Start the loopback WebDAV fixture before running this test.")
        let app = launchBackupSettings()
        defer { app.terminate() }
        let field = app.textFields["WebDAV 目录地址"]
        let directory = "http://127.0.0.1:\(port)/dav/ui-\(UUID().uuidString.prefix(12))/backups"
        revealBackupElement(field, in: app, towardBottom: false)
        field.tap()
        field.typeText(directory + "\n")
        XCTAssertEqual(field.value as? String, directory)
        tapBackupButton(app.buttons["立即同步"], in: app)

        let prefix = "已上传备份："
        let receipt = app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ AND label BEGINSWITH %@ AND label ENDSWITH[c] %@",
            "backup.status", prefix, ".zip"
        )).firstMatch
        XCTAssertTrue(receipt.waitForExistence(timeout: 45), backupState(in: app))
        XCTAssertTrue(receipt.isHittable, "The upload result should be visible without scrolling.")
        let filename = String(receipt.label.dropFirst(prefix.count))
        XCTAssertTrue(filename.hasPrefix("legado-ios-"), filename)

        tapBackupButton(app.buttons["从 WebDAV 选择备份恢复"], in: app)
        XCTAssertTrue(app.navigationBars["云端备份"].waitForExistence(timeout: 15), backupState(in: app))
        let file = app.buttons["backup.remote." + filename]
        XCTAssertTrue(file.waitForExistence(timeout: 10) && file.isHittable, backupState(in: app))
        XCTAssertEqual(file.label, filename)
    }
}
