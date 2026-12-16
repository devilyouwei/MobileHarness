#if WRITER_UI_ACCEPTANCE && os(iOS)
    import XCTest

    /// Actual app clicks against a simulator seeded only with synthetic Writer evidence.
    @MainActor final class WriterRecordsUITests: XCTestCase {
        func capture(_ name: String, app: XCUIApplication) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        private func assertRequestHasNoDelegationLink(_ app: XCUIApplication) {
            XCTAssertTrue(app.navigationBars["Request details"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["writer.detail.overview"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.staticTexts["Assignment source"].exists)
            XCTAssertFalse(app.buttons["View assignment"].exists)
        }
        private func openSettings(_ app: XCUIApplication) {
            let skip = app.buttons["welcome.provider.skip"]
            if skip.waitForExistence(timeout: 30) {
                skip.tap()
                XCTAssertTrue(skip.waitForNonExistence(timeout: 20), app.debugDescription)
            }
            let settings = app.buttons["app.settings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 30), app.debugDescription)
            settings.tap()
            XCTAssertTrue(app.buttons["settings.writer.records"].waitForExistence(timeout: 20), app.debugDescription)
        }
        func testWriterInbox() throws {
            let app = XCUIApplication(bundleIdentifier: "dev.mobileharness.app")
            app.launchArguments += ["-application.language", "en"]
            app.launch()
            defer { app.terminate() }
            openSettings(app)
            app.buttons["settings.writer.records"].tap()
            let inbox = app.buttons["writer.inbox"]
            XCTAssertTrue(inbox.waitForExistence(timeout: 10))
            inbox.tap()
            XCTAssertTrue(app.navigationBars["Incoming messages"].waitForExistence(timeout: 10))
            let incoming = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "writer.inbox."))
                .firstMatch
            XCTAssertTrue(incoming.waitForExistence(timeout: 10))
            XCTAssertTrue(incoming.label.contains("Find a workspace"), incoming.label)
            capture("writer-inbox", app: app)
            incoming.tap()
            let requests = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "writer.request."))
            XCTAssertTrue(requests.firstMatch.waitForExistence(timeout: 10))
            XCTAssertEqual(requests.count, 1)
            XCTAssertFalse(
                app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "writer.edit.")).firstMatch.exists)
            capture("writer-management", app: app)
            requests.firstMatch.tap()
            assertRequestHasNoDelegationLink(app)
        }

        func testDelegationWorkspaceSeparation() throws {
            let app = XCUIApplication(bundleIdentifier: "dev.mobileharness.app")
            app.launchArguments += ["-application.language", "en"]
            app.launch()
            defer { app.terminate() }
            openSettings(app)
            app.buttons["settings.writer.records"].tap()
            XCTAssertTrue(app.staticTexts["No active workspace"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["writer.delegations"].exists)
            capture("writer-overview", app: app)
            let workspace = app.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "writer.workspace.workspace_")
            )
            .firstMatch
            XCTAssertTrue(workspace.waitForExistence(timeout: 10))
            workspace.tap()
            XCTAssertTrue(app.navigationBars["Workspace"].waitForExistence(timeout: 10))
            let edits = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "writer.edit."))
            let messages = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "writer.request."))
            XCTAssertTrue(edits.firstMatch.waitForExistence(timeout: 10))
            XCTAssertTrue(edits.firstMatch.label.contains("Retry limit reached"), edits.firstMatch.label)
            XCTAssertFalse(messages.firstMatch.exists)
            capture("writer-edit-outcomes", app: app)
            let original = edits.matching(NSPredicate(format: "label CONTAINS %@", "Published page")).firstMatch
            // The floating search bar can cover the center of a partially visible button
            // even when XCTest reports the exposed edge as hittable.
            let search = app.searchFields.firstMatch
            func visibleAboveSearch(_ row: XCUIElement) -> Bool {
                guard row.exists, row.isHittable else { return false }
                return !search.exists || search.frame.midY < app.frame.midY || row.frame.maxY <= search.frame.minY
            }
            for _ in 0..<24 {
                if visibleAboveSearch(original) { break }
                app.swipeUp()
            }
            XCTAssertTrue(original.isHittable, app.debugDescription)
            let header = app.buttons[original.identifier]
            header.tap()
            let expanded = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", "Expanded"), object: header)
            XCTAssertEqual(XCTWaiter.wait(for: [expanded], timeout: 5), .completed)
            capture("writer-edit-open", app: app)
            for _ in 0..<4 {
                if visibleAboveSearch(messages.firstMatch) { break }
                app.swipeUp()
            }
            let first = messages.firstMatch
            XCTAssertTrue(first.waitForExistence(timeout: 10))
            XCTAssertTrue(first.label.contains("Round 1"), first.label)
            XCTAssertTrue(app.staticTexts["2. Add header"].exists)
            capture("writer-edit-expanded", app: app)
            let identity = first.identifier
            first.tap()
            assertRequestHasNoDelegationLink(app)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.buttons[identity].waitForExistence(timeout: 10))
            capture("writer-edit-preserved", app: app)
        }
        func testSearchWriterEdits() throws {
            let app = XCUIApplication(bundleIdentifier: "dev.mobileharness.app")
            app.launchArguments += ["-application.language", "en"]
            app.launch()
            defer { app.terminate() }
            openSettings(app)
            app.buttons["settings.writer.records"].tap()
            let workspace = app.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "writer.workspace.workspace_")
            ).firstMatch
            XCTAssertTrue(workspace.waitForExistence(timeout: 10))
            workspace.tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap()
            search.typeText("Add header")
            let result = app.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "writer.edit.", "Published page")
            ).firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["writer.edit.task_22"].exists)
            capture("writer-edit-search", app: app)
        }
        func testAppOwnedSettingsPages() throws {
            let app = XCUIApplication(bundleIdentifier: "dev.mobileharness.app")
            app.launchArguments += ["-application.language", "en"]
            app.launch()
            defer { app.terminate() }
            openSettings(app)
            XCTAssertTrue(app.buttons["settings.assistant.records"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["settings.writer.records"].exists)
            XCTAssertFalse(app.buttons["settings.agent.records"].exists)
            XCTAssertFalse(app.buttons["settings.tasks.records"].exists)
            XCTAssertTrue(app.navigationBars["Settings"].exists)
            let userEntries: [(String, String)] = [
                ("settings.user.album", "Album"),
                ("settings.assistant.records", "My Assistant"),
                ("settings.writer.records", "My Writer"),
                ("settings.user.memory", "Memory"),
            ]
            var previousY = -Double.infinity
            for (identifier, title) in userEntries {
                let entry = app.descendants(matching: .any)[identifier].firstMatch
                XCTAssertTrue(entry.exists)
                XCTAssertTrue(entry.label.contains(title), entry.label)
                XCTAssertGreaterThan(entry.frame.midY, previousY)
                previousY = entry.frame.midY
            }
            XCTAssertTrue(app.buttons["settings.bluetooth.open"].label.contains("Bluetooth"))
            capture("settings-separate-records", app: app)
            app.buttons["settings.user.album"].tap()
            XCTAssertTrue(app.navigationBars["Album"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["album.import"].exists)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
            app.buttons["settings.assistant.records"].tap()
            XCTAssertTrue(app.navigationBars["My Assistant"].waitForExistence(timeout: 15), app.debugDescription)
            XCTAssertTrue(app.staticTexts["Current Conversation"].exists)
            XCTAssertTrue(app.staticTexts["Past Conversations"].exists)
            capture("assistant-conversation-list", app: app)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            app.buttons["settings.writer.records"].tap()
            XCTAssertTrue(app.navigationBars["My Writer"].waitForExistence(timeout: 10))
        }

        func testWriterRecords() throws {
            let app = XCUIApplication(bundleIdentifier: "dev.mobileharness.app")
            app.launchArguments += ["-application.language", "en"]
            app.launch()
            defer { app.terminate() }
            openSettings(app)
            app.buttons["settings.writer.records"].tap()
            XCTAssertTrue(app.navigationBars["My Writer"].waitForExistence(timeout: 10))
            let task = app.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "writer.workspace.workspace_")
            )
            .firstMatch
            XCTAssertTrue(task.waitForExistence(timeout: 15), app.debugDescription)
            capture("writer-task-list", app: app)
            task.tap()
            XCTAssertTrue(app.buttons["writer.workspace.files"].waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertTrue(app.buttons["writer.workspace.export"].exists)
            XCTAssertTrue(app.descendants(matching: .any)["writer.workspace.started"].exists)
            XCTAssertTrue(app.descendants(matching: .any)["writer.workspace.updated"].exists)
            XCTAssertFalse(app.staticTexts["Latest status"].exists)
            capture("writer-task-header", app: app)
            app.buttons["writer.workspace.files"].tap()
            XCTAssertTrue(app.staticTexts["index.html"].waitForExistence(timeout: 15), app.debugDescription)
            capture("writer-files", app: app)
            app.buttons["index.html"].tap()
            XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 15), app.debugDescription)
            capture("writer-file-preview", app: app)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            for (label, name) in [
                ("Export project PDF", "writer-pdf-share"), ("Export all source files (ZIP)", "writer-zip-share"),
            ] {
                app.buttons[label].tap()
                XCTAssertTrue(
                    app.collectionViews["activityCollectionView"].waitForExistence(timeout: 20), app.debugDescription)
                capture(name, app: app)
                app.buttons["header.closeButton"].tap()
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            let edit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "writer.edit.")).firstMatch
            XCTAssertTrue(edit.waitForExistence(timeout: 10))
            edit.tap()
            let request = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "writer.request."))
                .firstMatch
            if !request.exists { app.swipeUp() }
            XCTAssertTrue(request.waitForExistence(timeout: 10), app.debugDescription)
            request.tap()
            XCTAssertTrue(app.navigationBars["Request details"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["writer.detail.overview"].waitForExistence(timeout: 10))
            let metrics = app.buttons["writer.detail.generation"]
            for _ in 0..<20 where !metrics.isHittable { app.swipeUp() }
            XCTAssertTrue(metrics.exists)
            XCTAssertFalse(app.staticTexts["writer.request.ttft"].exists)
            metrics.tap()
            for _ in 0..<10 where !app.staticTexts["writer.request.ttft"].isHittable { app.swipeUp() }
            XCTAssertTrue(app.staticTexts["writer.request.ttft"].exists)
            XCTAssertTrue(app.staticTexts["writer.request.duration"].exists)
            capture("writer-native-request", app: app)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            let candidates = app.buttons.matching(
                NSPredicate(
                    format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "writer.request.", "Write index.html"))
            var tried = Set<String>()
            var foundContent = false
            var capturedRows = false
            for _ in 0..<10 {
                let next = candidates.allElementsBoundByIndex.map(\.identifier).first { !tried.contains($0) }
                guard let identifier = next else {
                    app.swipeUp()
                    if !capturedRows {
                        capture("writer-request-rows", app: app)
                        capturedRows = true
                    }
                    continue
                }
                tried.insert(identifier)
                app.buttons[identifier].tap()
                XCTAssertTrue(app.navigationBars["Request details"].waitForExistence(timeout: 10))
                if app.buttons["writer.request.content.toggle"].waitForExistence(timeout: 3) {
                    foundContent = true
                    break
                }
                app.navigationBars.buttons.element(boundBy: 0).tap()
                app.swipeUp()
                if !capturedRows {
                    capture("writer-request-rows", app: app)
                    capturedRows = true
                }
            }
            guard foundContent else {
                XCTFail(app.debugDescription)
                return
            }
            let content = app.staticTexts["writer.request.source"]
            XCTAssertTrue(app.buttons["writer.request.content.toggle"].label.contains("index.html"))
            XCTAssertFalse(content.exists, app.debugDescription)
            capture("writer-content-collapsed", app: app)
            app.buttons["writer.request.content.toggle"].tap()
            XCTAssertTrue(content.waitForExistence(timeout: 10), app.debugDescription)
            capture("writer-content-expanded", app: app)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            let source = app.buttons["writer.detail.tool-source"].firstMatch
            let overview = app.staticTexts["writer.detail.overview"]
            var opened = Set<String>()
            var foundSource = false
            for _ in 0..<14 {
                guard
                    let identifier = app.buttons.matching(
                        NSPredicate(format: "identifier BEGINSWITH %@", "writer.request.")
                    )
                    .allElementsBoundByIndex.first(where: { $0.isHittable && !opened.contains($0.identifier) })?
                    .identifier
                else {
                    app.swipeUp()
                    continue
                }
                opened.insert(identifier)
                app.buttons[identifier].tap()
                XCTAssertTrue(overview.waitForExistence(timeout: 10))
                let current = overview.label
                for _ in 0..<3 where !source.isHittable { app.swipeUp() }
                if source.isHittable {
                    source.tap()
                    XCTAssertTrue(overview.waitForExistence(timeout: 10))
                    XCTAssertNotEqual(overview.label, current)
                    capture("writer-tool-source", app: app)
                    app.navigationBars.buttons.element(boundBy: 0).tap()
                    foundSource = true
                }
                app.navigationBars.buttons.element(boundBy: 0).tap()
                if foundSource { break }
            }
            XCTAssertTrue(foundSource)
            app.swipeDown()
            let export = app.buttons["writer.workspace.export"]
            XCTAssertTrue(export.waitForExistence(timeout: 10))
            export.tap()
            let share = app.collectionViews["activityCollectionView"]
            XCTAssertTrue(share.waitForExistence(timeout: 15), app.debugDescription)
            capture("writer-export", app: app)
        }
    }
#endif
