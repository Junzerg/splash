import CryptoKit
import XCTest

@MainActor
final class ConnectTests: XCTestCase {
    func testChooseGatewayPresets() {
        let app = XCUIApplication()
        app.launch()
        continueAfterFailure = false
        let mac = app.buttons["ios-connect-host-mac"]
        // A previous test may have left a signed-in host on this simulator.
        if !mac.waitForExistence(timeout: 3) {
            let hosts = app.buttons["ios-project-server"]
            if hosts.waitForExistence(timeout: 5) {
                hosts.tap()
                app.buttons["ios-add-host"].tap()
            }
            let gateway = app.buttons["ios-connect-gateway"]
            if gateway.exists { gateway.tap() }
        }
        XCTAssertTrue(mac.waitForExistence(timeout: 12))
        let custom = app.buttons["ios-connect-host-custom"]
        let address = app.textFields["ios-custom-gateway"]
        let token = app.secureTextFields["ios-connect-token"]
        let submit = app.buttons["ios-connect-submit"]
        custom.tap()
        XCTAssertTrue(address.waitForExistence(timeout: 3))
        for id in ["go-rich-2", "nuc", "mac"] {
            let host = app.buttons["ios-connect-host-\(id)"]
            host.tap()
            XCTAssertTrue(host.wait(for: \.isSelected, toEqual: true, timeout: 3))
            XCTAssertFalse(address.exists)
            XCTAssertFalse(submit.isEnabled)
            if id == "go-rich-2" { capture("ios-three-hosts", in: app) }
            if id != "mac" {
                token.tap()
                token.typeText("fixture")
                XCTAssertTrue(submit.wait(for: \.isEnabled, toEqual: true, timeout: 3))
            }
        }
    }

    func testConnectAndLoadProjects() async throws {
        let environment = ProcessInfo.processInfo.environment
        let url = try XCTUnwrap(environment["SPLASH_IOS_URL"], "Run via just ios-test")
        let token = try XCTUnwrap(environment["SPLASH_IOS_TOKEN"])
        let projectName = try XCTUnwrap(environment["SPLASH_IOS_PROJECT_NAME"])
        let adaptive = environment["SPLASH_IOS_ADAPTIVE"] == "1"
        let longProjects = environment["SPLASH_IOS_LONG_PROJECTS"] == "1"
        let reconnect = environment["SPLASH_IOS_RECONNECT"] == "1"
        let app = XCUIApplication()
        if let ticket = environment["SPLASH_IOS_MEMOS_TOKEN"] {
            app.launchEnvironment["SPLASH_IOS_MEMOS_TOKEN"] = ticket
            app.launchEnvironment["SPLASH_IOS_MEMOS_URL"] = try XCTUnwrap(environment["SPLASH_IOS_CONTROL_URL"]) + "/hosts/test"
        }
        app.launch()
        continueAfterFailure = false

        let address = app.textFields["ios-connect-address"]
        let tokenField = app.secureTextFields["ios-connect-token"]
        let connect = app.buttons["ios-connect-submit"]

        let direct = app.buttons["ios-connect-direct"]
        if direct.exists || direct.waitForExistence(timeout: 3) { direct.tap() }
        XCTAssertTrue(address.waitForExistence(timeout: 15))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        capture("ios-direct-connect", in: app)
        address.tap()
        // A freshly booted simulator can consume the first keyboard tap.
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { address.tap() }
        address.typeText(url)
        XCTAssertEqual(address.value as? String, url)
        tokenField.tap()
        // A cold keyboard transition can leave the secure field without focus.
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { tokenField.tap() }
        tokenField.typeText("wrong")
        connect.tap()

        let error = app.descendants(matching: .any)["ios-connect-error"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 15))
        capture("ios-direct-connect-error", in: app)
        XCTAssertEqual(error.label, "The server token did not match.")
        XCTAssertFalse(app.descendants(matching: .any)["ios-project-row"].firstMatch.exists)

        // Place the caret after the rejected token. A second tap can select text
        // or open the edit menu instead of moving the caret to the end.
        tapVisible(tokenField, in: app, horizontal: 0.9)
        tokenField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "wrong".count))
        tokenField.typeText(token)
        connect.tap()

        let rows = app.descendants(matching: .any).matching(identifier: "ios-project-row")
        let project = rows.matching(NSPredicate(format: "label == %@", projectName)).firstMatch
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15))
        let savePrompt = app.sheets["Save Password?"]
        let needsSheetNavigation = ["SPLASH_IOS_GITHUB", "SPLASH_IOS_HOST_LIBRARY", "SPLASH_IOS_AGENTS", "SPLASH_IOS_RECOVERY_MEDIA", "SPLASH_IOS_TOOL_OUTPUT", "SPLASH_IOS_TEAM"]
            .contains { environment[$0] == "1" } || environment["SPLASH_IOS_MATRIX"] != nil
        if savePrompt.waitForExistence(timeout: needsSheetNavigation ? 28 : 5) {
            dismissPasswordPrompt(in: app)
        }
        if longProjects {
            capture("ios-long-projects-before-scroll", in: app)
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.78))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.22))
            for _ in 0..<8 {
                if project.exists && project.frame.midY > app.frame.minY + 100 && project.frame.midY < app.frame.maxY - 60 { break }
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
            }
            capture("ios-long-projects-after-scroll", in: app)
            XCTAssertTrue(project.exists && project.frame.midY < app.frame.maxY - 60)
        } else {
            XCTAssertTrue(project.waitForExistence(timeout: 15))
        }
        if environment["SPLASH_IOS_TEAM"] == "1" {
            let sort = app.segmentedControls["ios-project-sort"]
            XCTAssertTrue(sort.waitForExistence(timeout: 10))
            let other = rows.matching(NSPredicate(format: "label == %@", "Other Demo")).firstMatch
            XCTAssertLessThan(other.frame.minY, project.frame.minY)
            capture("ios-project-recent", in: app)
            sort.buttons.element(boundBy: 1).tap()
            XCTAssertTrue(rows.firstMatch.wait(for: \.label, toEqual: projectName, timeout: 8))
            capture("ios-project-order", in: app)
            toggleProjectPin(other, in: app)
            XCTAssertTrue(rows.firstMatch.wait(for: \.label, toEqual: "Other Demo", timeout: 8))
            capture("ios-project-pinned", in: app)
            toggleProjectPin(other, in: app)
            XCTAssertTrue(rows.firstMatch.wait(for: \.label, toEqual: projectName, timeout: 8))
        }
        let projectPosition = project.frame.midY
        capture("ios-direct-projects", in: app)
        XCTAssertEqual(project.label, projectName)
        XCTAssertFalse(app.webViews.firstMatch.exists)

        if environment["SPLASH_IOS_MATRIX"] != nil {
            try exerciseLiveMatrix(app, environment)
            return
        }
        if environment["SPLASH_IOS_GITHUB"] == "1" {
            guard URL(string: url)?.host == "localhost", environment["SPLASH_IOS_CONTROL_URL"] != nil else {
                XCTFail("Requires the isolated GitHub fixture")
                return
            }
            dismissPasswordPrompt(in: app)
            app.buttons["ios-project-server"].tap()
            let github = app.buttons["ios-host-github"]
            XCTAssertTrue(github.waitForExistence(timeout: 8))
            github.tap()
            let actions = app.buttons["ios-github-actions"]
            XCTAssertTrue(actions.waitForExistence(timeout: 15))
            if environment["SPLASH_IOS_FEEDS"] == "1" {
                try await exerciseFeeds(app, environment)
                return
            }
            let pr = app.buttons["ios-github-pull_request-7"].firstMatch
            XCTAssertTrue(pr.waitForExistence(timeout: 30))
            dismissPasswordPrompt(in: app)
            XCTAssertTrue(actions.wait(for: \.isHittable, toEqual: true, timeout: 8))
            capture("ios-github", in: app)
            let views = app.buttons["ios-github-views"]
            XCTAssertTrue(views.wait(for: \.isEnabled, toEqual: true, timeout: 15))
            views.tap()
            app.buttons["Save view"].tap()
            let viewName = app.alerts.textFields.firstMatch
            XCTAssertTrue(viewName.waitForExistence(timeout: 5))
            viewName.typeText("Review")
            app.alerts.buttons["Save"].tap()
            XCTAssertTrue(views.wait(for: \.label, toEqual: "Review", timeout: 8))
            views.tap()
            app.buttons["Update saved view"].tap()
            XCTAssertTrue(viewName.waitForExistence(timeout: 5))
            XCTAssertEqual(viewName.value as? String, "Review")
            viewName.typeText(" queue")
            app.alerts.buttons["Save"].tap()
            XCTAssertTrue(views.wait(for: \.label, toEqual: "Review queue", timeout: 8))
            views.tap()
            XCTAssertTrue(app.buttons["Save as new view"].waitForExistence(timeout: 4))
            XCTAssertFalse(app.buttons["Review"].exists)
            capture("ios-github-views", in: app)
            app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Review queue", "ios-github-views")).firstMatch.tap()
            if environment["SPLASH_IOS_WEB_PEER"] == "1" {
                try await control("rename-web-view", environment)
                app.buttons["Delete"].tap()
                let recover = app.buttons["ios-github-recover"]
                XCTAssertTrue(recover.waitForExistence(timeout: 10))
                XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "GitHub settings changed")).firstMatch.exists)
                capture("ios-github-conflict", in: app)
                recover.tap()
                XCTAssertTrue(recover.waitForNonExistence(timeout: 8))
                XCTAssertTrue(views.wait(for: \.isEnabled, toEqual: true, timeout: 20))
                views.tap()
                let latest = app.buttons["Team triage"].firstMatch
                XCTAssertTrue(latest.waitForExistence(timeout: 5))
                XCTAssertFalse(app.buttons["Review queue"].exists)
                capture("ios-github-reloaded", in: app)
                latest.tap()
            }
            app.buttons["Delete"].tap()
            XCTAssertTrue(views.wait(for: \.label, toEqual: "Views", timeout: 8))
            app.buttons["ios-github-filters"].tap()
            let apply = app.buttons["ios-github-apply"]
            XCTAssertTrue(apply.waitForExistence(timeout: 6))
            capture("ios-github-filters", in: app)
            apply.tap()
            XCTAssertTrue(apply.waitForNonExistence(timeout: 6))
            actions.tap()
            let run = app.buttons["ios-github-run-9002"].firstMatch
            XCTAssertTrue(run.waitForExistence(timeout: 20))
            capture("ios-github-actions", in: app)
            app.segmentedControls.buttons["Workflows"].firstMatch.tap()
            let flow = app.buttons["ios-github-workflow-101"].firstMatch
            XCTAssertTrue(flow.waitForExistence(timeout: 12))
            capture("ios-github-workflows", in: app)
            flow.tap()
            XCTAssertTrue(run.waitForExistence(timeout: 12))
            XCTAssertFalse(app.buttons["ios-github-run-8001"].exists)
            run.tap()
            let log = app.buttons["ios-github-log-7002"].firstMatch
            XCTAssertTrue(log.waitForExistence(timeout: 12))
            let attempt = app.buttons["ios-github-attempt"].firstMatch
            attempt.tap()
            app.buttons["1"].firstMatch.tap()
            let previous = app.buttons["ios-github-log-7001"].firstMatch
            XCTAssertTrue(previous.waitForExistence(timeout: 12))
            XCTAssertFalse(log.exists)
            let resultLabel = app.descendants(matching: .any)["ios-github-run-result"].firstMatch
            XCTAssertTrue(resultLabel.label.contains("Latest result"))
            capture("ios-github-earlier", in: app)
            attempt.tap()
            app.buttons["Latest · 2"].firstMatch.tap()
            XCTAssertTrue(log.waitForExistence(timeout: 12))
            XCTAssertFalse(previous.exists)
            XCTAssertFalse(resultLabel.label.contains("Latest result"))
            capture("ios-github-jobs", in: app)
            log.tap()
            let failure = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "FAILED")).firstMatch
            XCTAssertTrue(failure.waitForExistence(timeout: 12))
            capture("ios-github-log", in: app)
            let query = app.textFields["ios-github-log-query"]
            query.tap()
            query.typeText("FAILED")
            XCTAssertTrue(failure.exists)
            try backInSheet(app)
            XCTAssertTrue(log.waitForExistence(timeout: 8))
            try backInSheet(app)
            XCTAssertTrue(run.waitForExistence(timeout: 8))
            try backInSheet(app)
            let newIssue = app.buttons["ios-github-new"]
            XCTAssertTrue(newIssue.waitForExistence(timeout: 10))
            dismissPasswordPrompt(in: app)
            newIssue.tap()
            let repo = app.buttons["ios-github-repo"]
            XCTAssertTrue(repo.waitForExistence(timeout: 6))
            repo.tap()
            app.buttons["e2e/demo"].firstMatch.tap()
            let title = app.descendants(matching: .any)["ios-github-title"].firstMatch
            title.tap()
            title.typeText("Check calculator boundaries")
            let body = app.descendants(matching: .any)["ios-github-body"].firstMatch
            tapVisible(body, in: app)
            body.typeText("Check **zero** and negative values.")
            app.segmentedControls.firstMatch.buttons["Preview"].tap()
            let preview = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "negative values")).firstMatch
            XCTAssertTrue(preview.waitForExistence(timeout: 5))
            capture("ios-github-compose", in: app)
            app.buttons["Cancel"].firstMatch.tap()
            XCTAssertTrue(repo.waitForNonExistence(timeout: 6))
            dismissPasswordPrompt(in: app)
            newIssue.tap()
            XCTAssertTrue(title.waitForExistence(timeout: 6))
            XCTAssertEqual(title.value as? String, "Check calculator boundaries")
            app.buttons["ios-github-create"].tap()
            app.buttons["Publish issue"].firstMatch.tap()
            XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Created #42")).firstMatch.waitForExistence(timeout: 12))
            capture("ios-github-created", in: app)
            app.buttons["Done"].firstMatch.tap()
            // Adding the issue can push the PR beyond the list's realized cells.
            let created = app.buttons["ios-github-issue-42"].firstMatch
            XCTAssertTrue(created.waitForExistence(timeout: 15))
            if !pr.exists || !pr.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(pr.waitForExistence(timeout: 8))
            pr.tap()
            let comment = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "test still fails")).firstMatch
            XCTAssertTrue(comment.waitForExistence(timeout: 15))
            capture("ios-github-pr", in: app)
            app.swipeUp()
            if let folder = environment["SPLASH_IOS_LINK_FOLDER"], !folder.isEmpty {
                let link = app.buttons["ios-github-link"]
                if !link.isHittable { app.swipeUp() }
                XCTAssertTrue(link.waitForExistence(timeout: 8))
                // The AX row spans the form, but SwiftUI's Menu only hits its title.
                func openLinkMenu(_ item: XCUIElement) {
                    link.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
                    XCTAssertTrue(item.wait(for: \.isHittable, toEqual: true, timeout: 6))
                    item.tap()
                }
                openLinkMenu(app.buttons["Add a project folder…"].firstMatch)
                let path = app.descendants(matching: .any)["ios-project-folder"].firstMatch
                XCTAssertTrue(path.waitForExistence(timeout: 8))
                path.tap()
                path.typeText(folder)
                app.buttons["ios-folder-open"].tap()
                XCTAssertTrue(app.buttons["Parent folder"].waitForExistence(timeout: 8))
                capture("ios-github-folder", in: app)
                app.buttons["ios-folder-add"].tap()
                let newLink = app.staticTexts["ios-github-linked-Garden Demo"]
                XCTAssertTrue(newLink.waitForExistence(timeout: 12))
                if !newLink.isHittable { app.swipeUp() }
                capture("ios-github-linked", in: app)
                openLinkMenu(app.buttons["Remove manual links"].firstMatch)
                app.buttons["Remove links"].firstMatch.tap()
                XCTAssertTrue(newLink.waitForNonExistence(timeout: 8))
                XCTAssertTrue(app.staticTexts["ios-github-linked-Calculator Demo"].exists)
            }
            app.buttons["ios-github-agent"].firstMatch.tap()
            app.buttons["Claude Code"].firstMatch.tap()
            let start = app.buttons["ios-github-work"]
            XCTAssertTrue(start.wait(for: \.isEnabled, toEqual: true, timeout: 6))
            capture("ios-github-work", in: app)
            start.tap()
            let draft = app.textFields["ios-conversation-draft"]
            XCTAssertTrue(draft.waitForExistence(timeout: 20))
            XCTAssertTrue((draft.value as? String)?.contains("e2e/demo #7") == true)
            capture("ios-github-draft", in: app)
            return
        }
        if environment["SPLASH_IOS_PREFERENCES"] == "1" {
            dismissPasswordPrompt(in: app)
            app.buttons["ios-project-server"].tap()
            let preferences = app.buttons["ios-host-settings"]
            XCTAssertTrue(preferences.waitForExistence(timeout: 8))
            preferences.tap()
            let location = app.buttons["ios-preference-isolation"]
            XCTAssertTrue(location.waitForExistence(timeout: 10))
            dismissPasswordPrompt(in: app)
            capture("ios-preferences", in: app)
            app.buttons["ios-host-about"].tap()
            XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "/bin/bash")).firstMatch.waitForExistence(timeout: 8))
            capture("ios-about", in: app)
            app.swipeUp()
            app.buttons["SwiftTerm"].firstMatch.tap()
            XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Miguel de Icaza")).firstMatch.waitForExistence(timeout: 5))
            try backInSheet(app)
            try backInSheet(app)
            XCTAssertTrue(location.waitForExistence(timeout: 5))
            location.tap()
            app.buttons["New worktree"].firstMatch.tap()
            XCTAssertTrue(location.wait(for: \.isEnabled, toEqual: true, timeout: 8))
            app.segmentedControls.firstMatch.buttons["Dark"].tap()
            let size = app.steppers.firstMatch
            XCTAssertTrue(size.waitForExistence(timeout: 5))
            tapVisible(size, in: app, horizontal: 0.93)
            XCTAssertTrue(app.buttons["Use system text size"].waitForExistence(timeout: 6))
            capture("ios-preferences-dark", in: app)
            app.swipeDown()
            if preferences.waitForExistence(timeout: 2) { app.buttons["Done"].tap() }
            if location.exists { app.navigationBars["Settings"].buttons.firstMatch.tap(); app.buttons["Done"].tap() }
        }
        if environment["SPLASH_IOS_HOST_LIBRARY"] == "1" {
            dismissPasswordPrompt(in: app)
            let library = app.buttons["ios-host-library"]
            XCTAssertTrue(library.wait(for: \.isHittable, toEqual: true, timeout: 8))
            tapVisible(library, in: app)
            let result = app.buttons["ios-library-row"].firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 10))
            capture("ios-library", in: app)
            app.buttons["ios-library-create"].firstMatch.tap()
            let project = app.buttons["ios-library-project"].firstMatch
            XCTAssertTrue(project.waitForExistence(timeout: 6))
            capture("ios-library-projects", in: app)
            project.tap()
            let picker = app.descendants(matching: .any)["ios-agent-picker"].firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: 10))
            app.buttons["Close"].firstMatch.tap()
            XCTAssertTrue(picker.waitForNonExistence(timeout: 6))
            let search = app.searchFields.firstMatch
            if !search.isHittable { app.swipeDown() }
            search.tap()
            search.typeText("integers")
            let match = app.buttons.matching(NSPredicate(format:"identifier == %@ AND label CONTAINS %@", "ios-library-row", "integers")).firstMatch
            XCTAssertTrue(match.waitForExistence(timeout: 12))
            capture("ios-library-match", in: app)
            match.tap()
            XCTAssertTrue(app.buttons["ios-copy-code"].firstMatch.waitForExistence(timeout: 12))
            capture("ios-library-jump", in: app)
            return
        }
        if environment["SPLASH_IOS_ATTENTION"] == "1" {
            dismissPasswordPrompt(in: app)
            let inbox = app.buttons["ios-attention"]
            XCTAssertTrue(inbox.waitForExistence(timeout: 10))
            inbox.tap()
            let failed = app.buttons["ios-inbox-failed"]
            let review = app.buttons.matching(identifier: "ios-inbox-review")
                .matching(NSPredicate(format: "label == %@", "Check calculator results")).firstMatch
            XCTAssertTrue(failed.waitForExistence(timeout: 10))
            XCTAssertTrue(review.exists)
            dismissPasswordPrompt(in: app)
            capture("ios-attention", in: app)
            tapVisible(app.buttons["Dismiss"].firstMatch, in: app)
            XCTAssertTrue(failed.waitForNonExistence(timeout: 10))
            tapVisible(review, in: app)
            XCTAssertTrue(app.buttons["ios-review-done"].waitForExistence(timeout: 12))
            XCTAssertTrue(app.segmentedControls.firstMatch.buttons["Changed"].isSelected)
            capture("ios-attention-changes", in: app)
            return
        }
        if environment["SPLASH_IOS_AGENTS"] == "1" {
            guard URL(string: url)?.host == "localhost", environment["SPLASH_IOS_CONTROL_URL"] != nil else {
                XCTFail("Requires isolated fixture CLI")
                return
            }
            let hosts = app.buttons["ios-project-server"]
            tapVisible(hosts, in: app)
            let agents = app.buttons["ios-host-agents"]
            if !agents.waitForExistence(timeout: 3) {
                dismissPasswordPrompt(in: app)
                if !agents.exists && hosts.exists { tapVisible(hosts, in: app) }
            }
            XCTAssertTrue(agents.waitForExistence(timeout: 8))
            agents.tap()
            let claude = app.buttons["ios-host-agent-claude"]
            XCTAssertTrue(claude.waitForExistence(timeout: 20))
            app.buttons["ios-agents-check"].tap()
            let available = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "ios-host-agent-claude", "2.10.0")).firstMatch
            XCTAssertTrue(available.waitForExistence(timeout: 35))
            XCTAssertTrue(app.descendants(matching: .any)["ios-agent-progress"].firstMatch.waitForNonExistence(timeout: 25))
            dismissPasswordPrompt(in: app)
            XCTAssertTrue(claude.wait(for: \.isHittable, toEqual: true, timeout: 6))
            capture("ios-agents", in: app)
            if environment["SPLASH_IOS_BATCH"] == "1" {
                let batch = app.buttons["ios-agents-batch"]
                XCTAssertTrue(batch.label.contains("(2)"))
                batch.tap()
                let confirm = app.buttons["Update CLIs"]
                XCTAssertTrue(confirm.waitForExistence(timeout: 5))
                capture("ios-agents-confirm", in: app)
                confirm.tap()
                for (id, version) in [("claude", "2.10.0"), ("codex", "0.99.0")] {
                    let updated = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                        "ios-host-agent-" + id, "Updated to v" + version)).firstMatch
                    XCTAssertTrue(updated.waitForExistence(timeout: 35))
                }
                XCTAssertTrue(batch.waitForNonExistence(timeout: 5))
                XCTAssertTrue(app.descendants(matching: .any)["ios-agent-progress"].firstMatch.waitForNonExistence(timeout: 15))
                dismissPasswordPrompt(in: app)
                XCTAssertTrue(claude.wait(for: \.isHittable, toEqual: true, timeout: 10))
                capture("ios-agents-updated", in: app)
                claude.tap()
                let field = app.descendants(matching: .any)["ios-agent-args"].firstMatch
                let save = app.buttons["ios-agent-save-args"]
                for _ in 0..<6 where !field.isHittable { app.swipeUp() }
                field.tap()
                field.typeText("--verbose")
                save.tap()
                XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: false, timeout: 8))
                try backInSheet(app)
                XCTAssertTrue(claude.wait(for: \.isHittable, toEqual: true, timeout: 10))
                claude.tap()
                for _ in 0..<6 where !field.isHittable { app.swipeUp() }
                app.swipeUp()
                XCTAssertEqual(field.value as? String, "--verbose")
                capture("ios-agent-arguments", in: app)
                return
            }
            claude.tap()
            let install = app.buttons["ios-agent-install"]
            XCTAssertTrue(install.waitForExistence(timeout: 10))
            if environment["SPLASH_IOS_BUSY"] == "1" {
                XCTAssertFalse(install.isEnabled)
                XCTAssertFalse(app.buttons["ios-agents-batch"].exists)
                let connected = app.buttons["ios-agent-connected"].firstMatch
                let disconnect = app.buttons["ios-agent-disconnect"]
                XCTAssertTrue(connected.waitForExistence(timeout: 6))
                XCTAssertFalse(disconnect.exists)
                dismissPasswordPrompt(in: app)
                capture("ios-agent-busy", in: app)
                connected.tap()
                let stop = app.buttons["ios-conversation-stop"]
                XCTAssertTrue(stop.waitForExistence(timeout: 10))
                stop.tap()
                XCTAssertTrue(stop.waitForNonExistence(timeout: 10))
                app.navigationBars.firstMatch.buttons.firstMatch.tap()
                XCTAssertTrue(app.buttons["ios-new-session"].waitForExistence(timeout: 8))
                app.navigationBars.firstMatch.buttons.firstMatch.tap()
                XCTAssertTrue(hosts.waitForExistence(timeout: 8))
                tapVisible(hosts, in: app)
                XCTAssertTrue(agents.waitForExistence(timeout: 6))
                agents.tap()
                XCTAssertTrue(claude.wait(for: \.isHittable, toEqual: true, timeout: 15))
                claude.tap()
                XCTAssertTrue(disconnect.waitForExistence(timeout: 12))
                capture("ios-agent-idle", in: app)
                disconnect.tap()
                app.buttons["Disconnect"].tap()
                XCTAssertTrue(connected.waitForNonExistence(timeout: 12))
                app.buttons["ios-agent-check"].tap()
                XCTAssertTrue(install.wait(for: \.isEnabled, toEqual: true, timeout: 35))
            }
            XCTAssertTrue(install.isEnabled)
            capture("ios-agent-update", in: app)
            install.tap()
            app.buttons["Update now"].tap()
            XCTAssertTrue(app.staticTexts["Updated to v2.10.0"].waitForExistence(timeout: 35))
            XCTAssertTrue(install.waitForNonExistence(timeout: 8))
            dismissPasswordPrompt(in: app)
            XCTAssertTrue(app.buttons["ios-agent-check"].wait(for: \.isHittable, toEqual: true, timeout: 6))
            capture("ios-agent-updated", in: app)
            if environment["SPLASH_IOS_RESOURCES"] == "1" {
                app.buttons["ios-agent-resources"].tap()
                let skill = app.buttons["ios-resource-skill"].firstMatch
                XCTAssertTrue(skill.waitForExistence(timeout: 12))
                skill.tap()
                let source = app.switches["Show Markdown source"].firstMatch
                XCTAssertTrue(source.waitForExistence(timeout: 8))
                capture("ios-agent-skill", in: app)
                app.navigationBars.firstMatch.buttons.firstMatch.tap()
                let pages = app.segmentedControls.firstMatch
                XCTAssertTrue(pages.waitForExistence(timeout: 8))
                pages.buttons["Commands"].tap()
                let command = app.buttons["ios-resource-command"].firstMatch
                XCTAssertTrue(command.waitForExistence(timeout: 8))
                capture("ios-agent-commands", in: app)
                command.tap()
                XCTAssertTrue(source.waitForExistence(timeout: 8))
                app.navigationBars.firstMatch.buttons.firstMatch.tap()
                XCTAssertTrue(pages.waitForExistence(timeout: 8))
                pages.buttons["MCP"].tap()
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "SAMPLE_TOKEN")).firstMatch.waitForExistence(timeout: 8))
                XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "hidden-value")).firstMatch.exists)
                capture("ios-agent-mcp", in: app)
            }
            return
        }
        let folder = environment["SPLASH_IOS_LIBRARY"] ?? ""
        let pushTest = environment["SPLASH_IOS_PUSH"] == "1"
        if !folder.isEmpty || pushTest {
            let hosts = app.buttons["ios-project-server"]
            tapVisible(hosts, in: app)
            let settings = app.buttons["ios-notifications"]
            // iOS can present the password sheet after the project list and intercept the first tap.
            if !settings.waitForExistence(timeout: 3) {
                dismissPasswordPrompt(in: app)
                if !settings.exists && hosts.exists { tapVisible(hosts, in: app) }
            }
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            settings.tap()
            XCTAssertTrue(app.switches.firstMatch.waitForExistence(timeout: 5))
            capture("ios-notifications", in: app)
            if pushTest {
                let toggle = app.switches.firstMatch
                tapVisible(toggle, in: app, horizontal: 0.90)
                app.buttons["Save"].tap()
                let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
                let allow = board.alerts.buttons["Allow"].firstMatch
                XCTAssertTrue(allow.waitForExistence(timeout: 8))
                allow.tap()
                try await Task.sleep(for: .seconds(2))
                app.terminate()
                try await control("push", environment)
                let banner = board.descendants(matching: .any).matching(
                    NSPredicate(format: "label CONTAINS %@", "Calculator checks finished")
                ).firstMatch
                XCTAssertTrue(banner.waitForExistence(timeout: 8))
                tapVisible(banner, in: board)
                XCTAssertTrue(app.buttons["ios-conversation-send"].waitForExistence(timeout: 20))
                XCTAssertTrue(app.navigationBars.firstMatch.staticTexts["Check calculator results"].exists)
                capture("ios-notification-route", in: app)
                if let second = environment["SPLASH_IOS_SECOND_URL"], !second.isEmpty {
                    try exerciseHostIsolation(app, second, try XCTUnwrap(environment["SPLASH_IOS_SECOND_TOKEN"]), projectName)
                    XCTAssertTrue(app.navigationBars.firstMatch.staticTexts["Second host calculation"].exists)
                    try await control("push", environment)
                    XCTAssertTrue(banner.waitForExistence(timeout: 8))
                    tapVisible(banner, in: board)
                    XCTAssertTrue(app.navigationBars.firstMatch.staticTexts["Check calculator results"].waitForExistence(timeout: 20))
                    let draft = app.textFields["ios-conversation-draft"]
                    XCTAssertTrue(draft.waitForExistence(timeout: 10))
                    XCTAssertEqual(draft.value as? String, "Only on the first host")
                    capture("ios-notification-cross-host", in: app)
                }
                return
            }
            app.buttons["Cancel"].tap()
            let add = app.buttons["ios-add-project"]
            XCTAssertTrue(add.waitForExistence(timeout: 5))
            add.tap()
            let path = app.descendants(matching: .any)["ios-project-folder"].firstMatch
            XCTAssertTrue(path.waitForExistence(timeout: 5))
            path.tap()
            path.typeText(folder)
            app.buttons["ios-folder-open"].tap()
            XCTAssertTrue(app.buttons["Parent folder"].waitForExistence(timeout: 8))
            capture("ios-browse-folder", in: app)
            app.buttons["ios-folder-add"].tap()
            XCTAssertTrue(rows.matching(NSPredicate(format: "label == %@", "Garden Demo")).firstMatch.waitForExistence(timeout: 10))
            capture("ios-added-project", in: app)
            let garden = rows.matching(NSPredicate(format: "label == %@", "Garden Demo")).firstMatch
            garden.press(forDuration: 1)
            app.buttons["Remove from Splash"].tap()
            let remove = app.buttons["Remove project"].firstMatch
            XCTAssertTrue(remove.waitForExistence(timeout: 5))
            capture("ios-remove-project", in: app)
            remove.tap()
            XCTAssertTrue(garden.waitForNonExistence(timeout: 10))
        }
        tapVisible(project, in: app, horizontal: 0.3)
        let sessions = app.descendants(matching: .any).matching(identifier: "ios-session-row")
        for _ in 0..<3 {
            if sessions.firstMatch.waitForExistence(timeout: 3) { break }
            if savePrompt.exists { dismissPasswordPrompt(in: app) }
            if project.isHittable { project.tap() }
        }
        XCTAssertTrue(sessions.firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Check calculator results"].exists)
        if environment["SPLASH_IOS_MEMOS_TOKEN"] != nil {
            if savePrompt.exists { dismissPasswordPrompt(in: app) }
            exerciseMobileTools(app, sessions)
            return
        }
        XCTAssertEqual(sessions.count, 1)
        // Autofill can finish presenting after the project transition on a fresh simulator.
        if savePrompt.exists { dismissPasswordPrompt(in: app) }
        capture("ios-project-sessions", in: app)
        if !folder.isEmpty {
            sessions.firstMatch.press(forDuration: 1)
            XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 5))
            app.buttons["Rename"].tap()
            let title = app.alerts.textFields.firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 5))
            tapVisible(title, in: app, horizontal: 0.96)
            title.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Check calculator results".count))
            title.typeText("Calculator reviewed")
            app.alerts.buttons["Save"].tap()
            let renamed = app.staticTexts["Calculator reviewed"]
            XCTAssertTrue(renamed.waitForExistence(timeout: 10))
            let search = app.searchFields.firstMatch
            if !search.exists { app.swipeDown() }
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.tap()
            search.typeText("missing")
            XCTAssertTrue(renamed.waitForNonExistence(timeout: 5))
            search.buttons.firstMatch.tap()
            search.typeText("reviewed")
            XCTAssertTrue(renamed.waitForExistence(timeout: 5))
            capture("ios-search", in: app)
            search.buttons.firstMatch.tap()
            search.typeText("integers")
            let result = app.descendants(matching: .any)["ios-search-excerpt"].firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 10))
            capture("ios-search-transcript", in: app)
            sessions.firstMatch.tap()
            XCTAssertTrue(app.buttons["ios-copy-code"].firstMatch.waitForExistence(timeout: 12))
            capture("ios-search-jump", in: app)
            return
        }

        if longProjects {
            let back = app.navigationBars.firstMatch.buttons.firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            tapVisible(back, in: app)
            XCTAssertTrue(project.waitForExistence(timeout: 10))
            XCTAssertEqual(project.frame.midY, projectPosition, accuracy: 12)
            return
        }

        if !adaptive && !reconnect && environment["SPLASH_IOS_INPUT"] != "1" {
            let start = app.buttons["ios-new-session"]
            XCTAssertTrue(start.waitForExistence(timeout: 8))
            let password = app.sheets["Save Password?"]
            for _ in 0..<3 {
                if password.exists { dismissPasswordPrompt(in: app) }
                if app.buttons["Close"].exists { break }
                start.tap()
                if app.buttons["Close"].waitForExistence(timeout: 3) { break }
            }
            XCTAssertTrue(app.buttons["ios-start-session"].waitForExistence(timeout: 20))
            capture("ios-new-session", in: app)
            if environment["SPLASH_IOS_WATCH"] == "1" {
                let refresh = app.buttons["ios-start-refresh"]
                XCTAssertTrue(app.staticTexts["ios-agent-readiness"].firstMatch.waitForExistence(timeout: 6))
                refresh.tap()
                XCTAssertTrue(refresh.wait(for: \.isEnabled, toEqual: true, timeout: 20))
                let unavailable = app.descendants(matching: .any)["ios-start-unavailable"].firstMatch
                unavailable.tap()
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Not installed")).firstMatch.waitForExistence(timeout: 5))
                capture("ios-agent-readiness", in: app)
                unavailable.tap()
            }
            if environment["SPLASH_IOS_PREFERENCES"] == "1" {
                let worktree = app.switches["New Git worktree"].firstMatch
                XCTAssertTrue(worktree.waitForExistence(timeout: 8))
                XCTAssertEqual(worktree.value as? String, "1")
                capture("ios-new-session-defaults", in: app)
                return
            }
            if let extra = environment["SPLASH_IOS_FOLDERS"], !extra.isEmpty {
                try await control("history", environment)
                app.buttons["Workspace folders"].tap()
                let paths = app.descendants(matching: .any)["ios-extra-folders"].firstMatch
                XCTAssertTrue(paths.waitForExistence(timeout: 8))
                paths.tap()
                paths.typeText(extra)
                capture("ios-workspace-folders", in: app)
                app.buttons["ios-start-session"].tap()
                let menu = app.buttons["ios-session-menu"]
                XCTAssertTrue(menu.waitForExistence(timeout: 12))
                menu.tap()
                app.buttons["ios-changes"].tap()
                XCTAssertTrue(app.descendants(matching: .any)["ios-git-branch"].firstMatch.waitForExistence(timeout: 12))
                XCTAssertTrue(app.descendants(matching: .any)["ios-review-item"].firstMatch.waitForExistence(timeout: 10))
                capture("ios-changes", in: app)
                return
            }
            app.buttons["Close"].tap()
        }
        XCTAssertFalse(app.buttons["ios-conversation-send"].exists)
        let conversationTitle = app.navigationBars.firstMatch.staticTexts["Check calculator results"]
        // The outgoing sheet may briefly expose a title at its navigation bar coordinates.
        let closeSheet = app.buttons["Close"]
        if !closeSheet.waitForNonExistence(timeout: 2), closeSheet.isHittable {
            closeSheet.tap()
        }
        XCTAssertTrue(closeSheet.waitForNonExistence(timeout: 4))
        for _ in 0..<3 {
            if conversationTitle.exists { break }
            if savePrompt.exists { dismissPasswordPrompt(in: app) }
            if sessions.firstMatch.isHittable { sessions.firstMatch.tap() }
            if conversationTitle.waitForExistence(timeout: 3) { break }
        }
        XCTAssertTrue(conversationTitle.waitForExistence(timeout: 5))
        let history = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "It should print")).firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 15))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        if environment["SPLASH_IOS_TEAM"] == "1" {
            try await exerciseTeam(app, environment)
            return
        }
        if environment["SPLASH_IOS_TOOL_OUTPUT"] == "1" {
            let activity = app.buttons["ios-conversation-activity"].firstMatch
            tapVisible(activity, in: app, horizontal: 0.25)
            let group = app.staticTexts["2 tools"].firstMatch
            XCTAssertTrue(group.waitForExistence(timeout: 5))
            tapVisible(group, in: app)
            let command = app.staticTexts["Run calculator"].firstMatch
            XCTAssertTrue(command.waitForExistence(timeout: 5))
            tapVisible(command, in: app)
            let copy = app.buttons["ios-copy-transcript"]
            XCTAssertTrue(copy.waitForExistence(timeout: 5))
            tapVisible(copy, in: app)
            try await control("check-command-copy", environment)
            let full = app.buttons["ios-tool-full"]
            if !full.isHittable { app.swipeUp() }
            capture("ios-tool-command", in: app)
            full.tap()
            let output = app.buttons["ios-copy-output"]
            XCTAssertTrue(output.waitForExistence(timeout: 6))
            XCTAssertTrue(app.staticTexts["Sample 1 passed"].exists)
            capture("ios-tool-output", in: app)
            output.tap()
            try await control("check-output-copy", environment)
            app.buttons["ios-tool-done"].tap()
            XCTAssertTrue(output.waitForNonExistence(timeout: 5))
            return
        }
        if environment["SPLASH_IOS_DIAGRAM"] == "1" {
            let toggle = app.buttons["ios-diagram-toggle"].firstMatch
            let size = app.buttons["ios-diagram-size"].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 30))
            XCTAssertTrue(app.staticTexts["ios-diagram-error"].firstMatch.waitForExistence(timeout: 12))
            XCTAssertFalse(app.webViews.firstMatch.exists)
            capture("ios-diagram", in: app)
            size.tap()
            XCTAssertEqual(size.label, "Fit")
            size.tap()
            toggle.tap()
            XCTAssertTrue(size.waitForNonExistence(timeout: 6))
            capture("ios-diagram-source", in: app)
            toggle.tap()
            XCTAssertTrue(size.waitForExistence(timeout: 6))
            if environment["SPLASH_IOS_CONTINUATION"] != "1" { return }
        }
        if environment["SPLASH_IOS_TERMINAL"] == "1" {
            let menu = app.buttons["ios-session-menu"]
            let open = app.buttons["ios-terminal-open"]
            let output = app.buttons["ios-terminal-output"]
            let end = app.buttons["ios-terminal-end"]
            for pass in 0...1 {
                XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 6))
                tapVisible(menu, in: app)
                XCTAssertTrue(open.waitForExistence(timeout: 5))
                open.tap()
                XCTAssertTrue(output.waitForExistence(timeout: 8))
                XCTAssertTrue(output.wait(for: \.isEnabled, toEqual: true, timeout: 8))
                if pass == 0 {
                    let terminal = app.descendants(matching: .any)["ios-terminal-view"].firstMatch
                    XCTAssertTrue(terminal.waitForExistence(timeout: 5))
                    tapVisible(terminal, in: app)
                    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 6))
                    if environment["SPLASH_IOS_ZSH"] == "1" {
                        app.typeText("echo $ZSH_NAME\n")
                    }
                    app.typeText("cat calculator.py\n")
                    try await Task.sleep(for: .seconds(2))
                    capture("ios-shell", in: app)
                }
                output.tap()
                let code = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "print(2 + 3)")).firstMatch
                XCTAssertTrue(code.waitForExistence(timeout: 8))
                if environment["SPLASH_IOS_ZSH"] == "1" {
                    XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "zsh")).firstMatch.exists)
                }
                if pass == 1 { capture("ios-shell-reattached", in: app) }
                app.buttons["ios-terminal-output-done"].tap()
                XCTAssertTrue(end.wait(for: \.isHittable, toEqual: true, timeout: 6))
                if pass == 0 { app.buttons["ios-terminal-done"].tap() }
                else {
                    end.tap()
                    let confirm = app.buttons.matching(identifier: "ios-terminal-confirm").firstMatch
                    XCTAssertTrue(confirm.waitForExistence(timeout: 6))
                    capture("ios-shell-end", in: app)
                    confirm.tap()
                }
                XCTAssertTrue(output.waitForNonExistence(timeout: 8))
            }
            if environment["SPLASH_IOS_RPC"] != "1" { return }
        }
        if environment["SPLASH_IOS_RPC"] == "1" {
            let field = app.textFields["ios-conversation-draft"]
            field.tap()
            field.typeText("Check the actual printout.")
            tapVisible(app.buttons["ios-conversation-send"], in: app)
            let reply = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "subtracts instead of adding")).firstMatch
            XCTAssertTrue(reply.waitForExistence(timeout: 25))
            tapVisible(app.buttons["ios-session-menu"], in: app)
            let open = app.buttons["ios-rpc-open"]
            XCTAssertTrue(open.waitForExistence(timeout: 5))
            open.tap()
            let filter = app.textFields["ios-rpc-filter"]
            XCTAssertTrue(filter.waitForExistence(timeout: 10))
            XCTAssertTrue(app.descendants(matching: .any)["ios-rpc-row"].firstMatch.waitForExistence(timeout: 10))
            capture("ios-protocol", in: app)
            tapVisible(app.switches["ios-rpc-follow"].firstMatch, in: app, horizontal: 0.93)
            filter.tap()
            filter.typeText("session/prompt")
            let row = app.descendants(matching: .any)["ios-rpc-row"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 4))
            tapVisible(row, in: app)
            XCTAssertTrue(app.buttons["Copy summary"].firstMatch.waitForExistence(timeout: 5))
            capture("ios-protocol-filter", in: app)
            app.buttons["ios-rpc-done"].tap()
            XCTAssertTrue(filter.waitForNonExistence(timeout: 6))
            return
        }
        if environment["SPLASH_IOS_CONTINUATION"] == "1" {
            let draft = app.textFields["ios-conversation-draft"]
            draft.tap()
            let intro = app.buttons["Continue"].firstMatch
            if intro.waitForExistence(timeout: 1) { tapVisible(intro, in: app) }
            draft.typeText("/goal Add multiplication to the calculator.")
            tapVisible(app.buttons["ios-conversation-send"], in: app)
            func goal(_ label: String) -> XCUIElement {
                app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "ios-goal-bar", label)).firstMatch
            }
            let blocked = goal("Goal blocked")
            XCTAssertTrue(blocked.waitForExistence(timeout: 15))
            XCTAssertTrue(app.buttons["ios-conversation-stop"].waitForNonExistence(timeout: 5))
            if intro.exists { tapVisible(intro, in: app) }
            capture("ios-goal-blocked", in: app)
            XCTAssertTrue(app.staticTexts.matching(identifier: "ios-conversation-user").firstMatch.exists)
            draft.tap()
            draft.typeText("Include decimals and verify the result with tests.")
            blocked.tap()
            let append = app.buttons["ios-goal-append"]
            XCTAssertTrue(append.waitForExistence(timeout: 6))
            capture("ios-goal-clarify", in: app)
            append.tap()
            XCTAssertTrue(append.waitForNonExistence(timeout: 10))
            XCTAssertTrue(goal("Pursuing goal").waitForExistence(timeout: 8))
            XCTAssertTrue(app.buttons["ios-conversation-stop"].waitForExistence(timeout: 5))
            XCTAssertTrue(["", "Follow up", "Message"].contains(draft.value as? String ?? ""))
            capture("ios-goal-continued", in: app)
            try await control("finish-continuation", environment)
            XCTAssertTrue(goal("Goal complete").waitForExistence(timeout: 12))
            XCTAssertTrue(app.buttons["ios-conversation-stop"].waitForNonExistence(timeout: 5))
            // LazyVStack unloads earlier user rows when the resumed reply grows.
            try await control("verify-continuation", environment)
            capture("ios-goal-complete", in: app)
            return
        }
        if environment["SPLASH_IOS_GOAL"] == "1" {
            try await exerciseGoal(app, environment)
            return
        }
        if environment["SPLASH_IOS_REVIEW"] == "1" {
            let draft = app.textFields["ios-conversation-draft"]
            draft.tap()
            draft.typeText("Independent draft")
            app.buttons["ios-session-menu"].tap()
            app.buttons["ios-session-review"].tap()
            let all = app.buttons["ios-review-all"]
            XCTAssertTrue(all.waitForExistence(timeout: 10))
            capture("ios-turn-review", in: app)
            all.tap()
            XCTAssertTrue(app.staticTexts["1 / 2"].waitForExistence(timeout: 8))
            app.buttons["ios-review-next"].tap()
            XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout: 6))
            XCTAssertTrue(app.staticTexts["+ 0 + 0 = 0"].waitForExistence(timeout: 8))
            capture("ios-review-all-files", in: app)
            app.buttons["ios-review-previous"].tap()
            XCTAssertTrue(app.staticTexts["1 / 2"].waitForExistence(timeout: 6))
            XCTAssertTrue(app.staticTexts["+ print(2 + 3)"].waitForExistence(timeout: 8))
            app.navigationBars["calculator.py"].buttons.firstMatch.tap()
            XCTAssertTrue(all.waitForExistence(timeout: 6))
            app.swipeUp()
            let mark = app.buttons["ios-review-mark"]
            XCTAssertTrue(mark.waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["Missing zero case"].firstMatch.exists || app.staticTexts["Run calculator"].firstMatch.exists)
            capture("ios-review-errors", in: app)
            mark.tap()
            XCTAssertTrue(mark.waitForNonExistence(timeout: 8))
            let feedback = app.descendants(matching: .any)["ios-review-feedback"].firstMatch
            feedback.tap()
            feedback.typeText("Cover zero inputs")
            let submit = app.buttons["ios-review-submit"]
            submit.tap()
            XCTAssertTrue(app.staticTexts["Fixture rejected this message."].waitForExistence(timeout: 10))
            XCTAssertEqual(feedback.value as? String, "Cover zero inputs")
            capture("ios-review-rejected", in: app)
            submit.tap()
            let retry = app.buttons["ios-review-retry"]
            XCTAssertTrue(retry.waitForExistence(timeout: 12))
            capture("ios-review-unknown", in: app)
            retry.tap()
            app.buttons["Retry delivery"].tap()
            XCTAssertTrue(retry.waitForNonExistence(timeout: 10))
            XCTAssertTrue(draft.waitForExistence(timeout: 8))
            XCTAssertEqual(draft.value as? String, "Independent draft")
            return
        }
        if environment["SPLASH_IOS_FIND"] == "1" {
            let draft = app.textFields["ios-conversation-draft"]
            draft.tap()
            draft.typeText("Keep this draft")
            let menu = app.buttons["ios-session-menu"]
            // During the first keyboard transition XCTest can resolve the menu
            // to a non-hittable navigation item with a (-1, -1) hit point.
            XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 6))
            tapVisible(menu, in: app)
            let openFind = app.buttons["ios-find-open"]
            XCTAssertTrue(openFind.waitForExistence(timeout: 5))
            openFind.tap()
            let field = app.textFields["ios-find-field"]
            let count = app.staticTexts["ios-find-count"]
            XCTAssertTrue(field.waitForExistence(timeout: 8))
            field.tap()
            field.typeText("Result for")
            XCTAssertTrue(count.wait(for: \.label, toEqual: "1/400", timeout: 12))
            let first = app.staticTexts["Result for 1 is correct."].firstMatch
            XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 10))
            capture("ios-find-first", in: app)
            app.buttons["ios-find-prev"].tap()
            XCTAssertTrue(count.wait(for: \.label, toEqual: "400/400", timeout: 6))
            XCTAssertTrue(app.staticTexts["Result for 400 is correct."].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 10))
            app.buttons["ios-find-next"].tap()
            XCTAssertTrue(count.wait(for: \.label, toEqual: "1/400", timeout: 6))
            field.typeText(" 217 is")
            XCTAssertTrue(count.wait(for: \.label, toEqual: "1/1", timeout: 8))
            XCTAssertTrue(app.staticTexts["Result for 217 is correct."].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 10))
            capture("ios-find-inline", in: app)
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Result for 217 is".count))
            field.typeText("python calculator.py")
            XCTAssertTrue(count.wait(for: \.label, toEqual: "1/1", timeout: 8))
            XCTAssertTrue(app.staticTexts["Input"].firstMatch.waitForExistence(timeout: 10))
            capture("ios-find-tool", in: app)
            app.buttons["ios-find-close"].tap()
            XCTAssertTrue(draft.waitForExistence(timeout: 6))
            XCTAssertEqual(draft.value as? String, "Keep this draft")
            return
        }
        if environment["SPLASH_IOS_LONG_HISTORY"] == "1" {
            XCTAssertTrue(history.isHittable)
            app.swipeDown()
            let jump = app.buttons["ios-conversation-latest"]
            XCTAssertTrue(jump.waitForExistence(timeout: 5))
            capture("ios-long-history", in: app)
            jump.tap()
            XCTAssertTrue(jump.waitForNonExistence(timeout: 5))
            XCTAssertTrue(history.waitForExistence(timeout: 8))
            return
        }
        if adaptive {
            XCTAssertTrue(app.navigationBars.firstMatch.staticTexts["Stopped"].exists)
            XCTAssertTrue(app.buttons["ios-conversation-send"].exists)
            capture("ios-conversation-dark-large-text", in: app)
            return
        }
        if let second = environment["SPLASH_IOS_SECOND_URL"], !second.isEmpty {
            try exerciseHostIsolation(app, second, try XCTUnwrap(environment["SPLASH_IOS_SECOND_TOKEN"]), projectName)
            return
        }
        if environment["SPLASH_IOS_RECOVERY"] == "1" {
            try await exerciseDeliveryRecovery(app, environment)
            return
        }
        if environment["SPLASH_IOS_DECISIONS"] == "1" || environment["SPLASH_IOS_LIFECYCLE"] == "1" {
            try await exerciseNewSessions(app, environment)
            return
        }
        if environment["SPLASH_IOS_INPUT"] == "1" {
            try await exerciseInput(app, project: project)
            return
        }
        let resultCell = app.staticTexts["Result, -1"].firstMatch
        XCTAssertTrue(resultCell.waitForExistence(timeout: 5))
        capture("ios-conversation", in: app)
        if !reconnect {
            resultCell.press(forDuration: 0.8)
            let select = app.buttons["ios-message-select"].firstMatch
            XCTAssertTrue(select.waitForExistence(timeout: 4))
            capture("ios-message-menu", in: app)
            select.tap()
            let message = app.textViews["ios-message-text"]
            XCTAssertTrue(message.waitForExistence(timeout: 5))
            let word = message.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: 72, dy: 26))
            word.press(forDuration: 0.8)
            let copySelection = app.menuItems["Copy"].firstMatch
            XCTAssertTrue(copySelection.waitForExistence(timeout: 4))
            capture("ios-message-selection", in: app)
            copySelection.tap()
            if environment["SPLASH_IOS_CONTROL_URL"] != nil {
                try await control("verify-selection", environment)
            }
            app.buttons["ios-message-done"].tap()
            XCTAssertTrue(message.waitForNonExistence(timeout: 4))
            app.buttons["ios-session-menu"].tap()
            let files = app.buttons["ios-files"]
            XCTAssertTrue(files.waitForExistence(timeout: 5))
            files.tap()
            let file = app.descendants(matching: .any).matching(identifier: "ios-review-item").firstMatch
            XCTAssertTrue(file.waitForExistence(timeout: 8))
            let folderRow = app.buttons["ios-review-folder"].firstMatch
            XCTAssertTrue(folderRow.waitForExistence(timeout: 5))
            folderRow.tap()
            let nested = app.staticTexts["addition.txt"].firstMatch
            XCTAssertTrue(nested.waitForExistence(timeout: 6))
            capture("ios-files", in: app)
            if environment["SPLASH_IOS_WATCH"] == "1" {
                let picture = app.staticTexts["splash.png"].firstMatch
                XCTAssertTrue(picture.waitForExistence(timeout: 6))
                picture.tap()
                let zoom = app.buttons["ios-file-zoom"]
                XCTAssertTrue(zoom.waitForExistence(timeout: 10))
                capture("ios-file-image", in: app)
                zoom.tap()
                XCTAssertEqual(zoom.label, "Fit to screen")
                zoom.tap()
                try backInSheet(app)
                XCTAssertTrue(nested.waitForExistence(timeout: 6))
            }
            let scope = app.segmentedControls.firstMatch
            // XCTest may report {-1, -1} for a segment while the list transitions.
            tapVisible(scope, in: app, horizontal: 0.25)
            XCTAssertTrue(folderRow.waitForNonExistence(timeout: 5))
            XCTAssertTrue(file.waitForExistence(timeout: 8))
            tapVisible(scope, in: app, horizontal: 0.75)
            XCTAssertTrue(nested.waitForExistence(timeout: 6))
            let filter = app.textFields["ios-review-filter"]
            filter.tap()
            filter.typeText("calculator")
            XCTAssertTrue(nested.waitForNonExistence(timeout: 4))
            XCTAssertTrue(file.waitForExistence(timeout: 4))
            file.tap()
            XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "print(2 + 3)")).firstMatch.waitForExistence(timeout: 8))
            capture("ios-file", in: app)
            let watching = environment["SPLASH_IOS_WATCH"] == "1"
            if watching {
                try await control("workspace-edit", environment)
                let updated = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "print(8 + 13)")).firstMatch
                XCTAssertTrue(updated.waitForExistence(timeout: 15))
                capture("ios-live-file", in: app)
            }
            let download = app.buttons["ios-download"]
            XCTAssertTrue(download.waitForExistence(timeout: 5))
            download.tap()
            let share = app.buttons["ios-download-share"]
            XCTAssertTrue(share.waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["calculator.py"].firstMatch.exists)
            capture("ios-file-download", in: app)
            app.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(share.waitForNonExistence(timeout: 6))
            app.buttons["ios-file-diff"].tap()
            XCTAssertTrue(app.staticTexts[watching ? "+ print(8 + 13)" : "+ print(2 + 3)"].waitForExistence(timeout: 8))
            capture(watching ? "ios-live-diff" : "ios-diff", in: app)
            if watching {
                try await control("workspace-restore", environment)
                XCTAssertTrue(app.staticTexts["+ print(2 + 3)"].waitForExistence(timeout: 15))
                XCTAssertTrue(app.staticTexts["+ print(8 + 13)"].waitForNonExistence(timeout: 5))
                capture("ios-live-restored", in: app)
                let layout = app.segmentedControls["ios-diff-layout"]
                XCTAssertTrue(layout.waitForExistence(timeout: 6))
                tapVisible(layout, in: app, horizontal: 0.75)
                let allLines = app.switches["ios-diff-whole"].firstMatch
                XCTAssertTrue(allLines.waitForExistence(timeout: 6))
                tapVisible(allLines, in: app, horizontal: 0.92)
                XCTAssertTrue(app.staticTexts["Before"].waitForExistence(timeout: 5))
                XCTAssertTrue(app.staticTexts["print(2 - 3)"].exists)
                XCTAssertTrue(app.staticTexts["print(2 + 3)"].exists)
                capture("ios-diff-split", in: app)
                tapVisible(layout, in: app, horizontal: 0.25)
                XCTAssertTrue(app.staticTexts["+ print(2 + 3)"].waitForExistence(timeout: 5))
            }
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
            app.buttons["ios-review-done"].tap()
            let changes = app.buttons["ios-changes"]
            XCTAssertTrue(app.buttons["ios-review-done"].waitForNonExistence(timeout: 5))
            // A just-dismissed sheet can leave an outgoing menu in the AX tree.
            // Re-query the new menu after its transition and verify the destination.
            let sessionMenu = app.buttons["ios-session-menu"]
            for _ in 0..<3 {
                if file.exists { break }
                if !changes.exists && sessionMenu.isHittable { sessionMenu.tap() }
                if changes.waitForExistence(timeout: 2) {
                    tapVisible(changes, in: app)
                    if file.waitForExistence(timeout: 3) { break }
                }
            }
            XCTAssertTrue(file.waitForExistence(timeout: 8))
            XCTAssertTrue(scope.buttons["Changed"].isSelected)
            capture("ios-changes", in: app)
            app.buttons["ios-review-done"].tap()
            let copy = app.buttons["ios-copy-code"].firstMatch
            tapVisible(copy, in: app)
            if !copy.wait(for: \.label, toEqual: "Copied", timeout: 1) {
                copy.tap()
                XCTAssertTrue(copy.wait(for: \.label, toEqual: "Copied", timeout: 2))
            }
            let activity = app.descendants(matching: .any)["ios-conversation-activity"].firstMatch
            tapVisible(activity, in: app, horizontal: 0.25)
            let group = app.staticTexts["2 tools"].firstMatch
            if !group.waitForExistence(timeout: 2) { tapVisible(activity, in: app, horizontal: 0.25) }
            XCTAssertTrue(group.waitForExistence(timeout: 4))
            capture("ios-activity-group", in: app)
            tapVisible(group, in: app)
            let tool = app.staticTexts["Read calculator.py"]
            XCTAssertTrue(tool.waitForExistence(timeout: 5))
            tapVisible(tool, in: app)
            XCTAssertTrue(app.staticTexts["Output"].waitForExistence(timeout: 4))
            capture("ios-conversation-activity", in: app)
            if environment["SPLASH_IOS_WATCH"] == "1" {
                let location = app.buttons["ios-tool-location"].firstMatch
                XCTAssertEqual(location.label, "calculator.py:1")
                location.tap()
                let position = app.staticTexts["ios-source-position"]
                XCTAssertTrue(position.waitForExistence(timeout: 8))
                XCTAssertEqual(position.label, "Line 1 of 2")
                capture("ios-source-position", in: app)
                app.buttons["ios-review-done"].tap()
                XCTAssertTrue(position.waitForNonExistence(timeout: 6))
            }
            tapVisible(activity, in: app, horizontal: 0.25)
        }

        let send = app.buttons["ios-conversation-send"]
        XCTAssertFalse(send.isEnabled)
        let draft = app.textFields["ios-conversation-draft"]
        tapVisible(draft, in: app, horizontal: 0.08)
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { draft.tap() }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let initialHeight = draft.frame.height
        let message = "Check the actual printout.\nExplain the result."
        draft.typeText(message)
        XCTAssertTrue(send.isEnabled)
        XCTAssertGreaterThan(draft.frame.height, initialHeight)
        XCTAssertLessThanOrEqual(send.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        capture("ios-conversation-compose", in: app)

        if reconnect {
            try await setFixtureConnected(false, environment: environment)
            let disconnected = app.descendants(matching: .any)["ios-conversation-disconnected"].firstMatch
            XCTAssertTrue(disconnected.waitForExistence(timeout: 20))
            XCTAssertFalse(send.isEnabled)
            XCTAssertEqual(draft.value as? String, message)
            XCTAssertTrue(history.exists)
            capture("ios-conversation-reconnecting", in: app)

            try await setFixtureConnected(true, environment: environment)
            XCTAssertTrue(disconnected.waitForNonExistence(timeout: 20))
            XCTAssertTrue(send.isEnabled)
            XCTAssertEqual(draft.value as? String, message)
            XCTAssertTrue(history.exists)
        }
        tapVisible(send, in: app)
        let reply = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "subtracts instead of adding")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 25))
        if reconnect { return }
        let stop = app.buttons["ios-conversation-stop"]
        XCTAssertTrue(stop.waitForNonExistence(timeout: 10))
        draft.tap()
        draft.typeText("Run the addition checks.")
        tapVisible(send, in: app)
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        let latest = app.buttons["ios-conversation-latest"]
        let line = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Test 12 ·")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 20))
        XCTAssertTrue(line.isHittable)
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.22))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.47))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(latest.waitForExistence(timeout: 5))
        let reading = try XCTUnwrap(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Test "))
            .allElementsBoundByIndex.first { $0.frame.minY > start.screenPoint.y && $0.frame.maxY < end.screenPoint.y })
        let position = reading.frame.minY
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(reading.frame.minY, position, accuracy: 12)
        capture("ios-conversation-stream", in: app)
        tapVisible(latest, in: app)
        XCTAssertTrue(latest.waitForNonExistence(timeout: 4))
        if environment["SPLASH_IOS_CONTROL_URL"] != nil {
            draft.tap()
            draft.typeText("Check edge cases next")
            // The on-device keyboard transition can invalidate a cached tap point.
            let keyboard = app.keyboards.firstMatch
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            for _ in 0..<20 {
                if send.isEnabled && send.isHittable && send.frame.maxY <= keyboard.frame.minY + 1 { break }
                try await Task.sleep(for: .milliseconds(200))
            }
            XCTAssertLessThanOrEqual(send.frame.maxY, keyboard.frame.minY + 1)
            send.tap()
            let queue = app.buttons["ios-queue"]
            XCTAssertTrue(queue.waitForExistence(timeout: 8))
            let pending = app.buttons["ios-pending-menu"].firstMatch
            XCTAssertTrue(pending.waitForExistence(timeout: 8))
            XCTAssertTrue(app.staticTexts["Check edge cases next"].waitForExistence(timeout: 4))
            capture("ios-pending", in: app)
            pending.tap()
            let edit = app.buttons["Edit message"]
            XCTAssertTrue(edit.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Cancel message"].exists)
            capture("ios-pending-menu", in: app)
            edit.tap()
            XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 8))
            app.buttons["Cancel"].tap()
            XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 8))
            capture("ios-queue", in: app)
            if environment["SPLASH_IOS_QUEUE_RACE"] == "1" {
                app.buttons["Done"].tap()
                XCTAssertTrue(pending.waitForExistence(timeout: 6))
                pending.tap()
                let cancel = app.buttons["Cancel message"]
                XCTAssertTrue(cancel.waitForExistence(timeout: 6))
                cancel.tap()
                XCTAssertTrue(pending.waitForNonExistence(timeout: 8))
                let failure = app.alerts["Queue update failed"]
                XCTAssertTrue(failure.waitForExistence(timeout: 8))
                XCTAssertTrue(failure.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "no longer queued")).firstMatch.exists)
                capture("ios-queue-race", in: app)
                failure.buttons["OK"].tap()
            } else {
                app.buttons["Remove"].tap()
                app.buttons["Done"].tap()
            }
        }
        tapVisible(stop, in: app)
        XCTAssertTrue(stop.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["ios-generation-stopped"].waitForExistence(timeout: 5))
        XCTAssertTrue(send.exists)
        if environment["SPLASH_IOS_CONTROL_URL"] != nil {
            try await exerciseNewSessions(app, environment)
        }
    }

    private func exerciseFeeds(_ app: XCUIApplication, _ environment: [String: String]) async throws {
        let pause = app.buttons["ios-github-pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        pause.tap()
        let resume = app.buttons["ios-github-resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 6))
        try await control("resume-feeds", environment)
        capture("ios-github-paused", in: app)
        resume.tap()
        let retry = app.buttons["ios-github-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 25))
        XCTAssertTrue(retry.wait(for: \.isEnabled, toEqual: true, timeout: 25))
        let progress = app.descendants(matching: .any)["ios-github-progress"].firstMatch
        XCTAssertEqual(progress.label, "14 of 15 feeds loaded")
        app.buttons["ios-github-failures"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "HTTP 404")).firstMatch.waitForExistence(timeout: 6))
        capture("ios-github-partial", in: app)
        try await control("heal-feeds", environment)
        retry.tap()
        XCTAssertTrue(progress.wait(for: \.label, toEqual: "15 of 15 feeds loaded", timeout: 15))
        XCTAssertFalse(retry.exists)
        capture("ios-github-recovered", in: app)
        app.buttons["ios-github-filters"].tap()
        app.segmentedControls.buttons["GitHub search"].firstMatch.tap()
        let text = app.textFields["ios-github-search-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 6))
        text.tap()
        text.typeText("Subtract")
        app.buttons["ios-github-apply"].tap()
        XCTAssertTrue(progress.wait(for: \.label, toEqual: "2 of 2 feeds loaded", timeout: 15))
        XCTAssertTrue(app.buttons["ios-github-issue-12"].firstMatch.waitForExistence(timeout: 8))
        capture("ios-github-search", in: app)
        app.buttons["ios-github-filters"].tap()
        let filter = app.textFields["ios-github-repo-filter"]
        for _ in 0..<3 where !filter.isHittable { app.swipeUp() }
        XCTAssertTrue(filter.waitForExistence(timeout: 6))
        filter.tap()
        filter.typeText("e2e/")
        let deselect = app.buttons["Deselect matching"]
        if !deselect.isHittable { app.swipeUp() }
        deselect.tap()
        let count = app.staticTexts["ios-github-selected"]
        XCTAssertEqual(count.label, "2 of 4 selected")
        capture("ios-github-repo-matches", in: app)
        app.buttons["Select matching"].tap()
        XCTAssertEqual(count.label, "4 of 4 selected")
        app.buttons["Cancel"].tap()
    }

    private func exerciseGoal(_ app: XCUIApplication, _ environment: [String: String]) async throws {
        app.buttons["ios-session-menu"].tap()
        let usage = app.buttons["ios-usage-menu"]
        XCTAssertTrue(usage.waitForExistence(timeout: 5))
        usage.tap()
        let left = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "73% left")).firstMatch
        XCTAssertTrue(left.waitForExistence(timeout: 12))
        capture("ios-agent-usage", in: app)
        app.buttons["ios-quota-refresh"].tap()
        app.buttons["Close"].tap()
        XCTAssertTrue(usage.waitForNonExistence(timeout: 5))
        let draft = app.textFields["ios-conversation-draft"]
        draft.tap()
        let intro = app.buttons["Continue"].firstMatch
        if intro.waitForExistence(timeout: 1) { tapVisible(intro, in: app) }
        draft.typeText("/goal Add multiplication and verify decimal inputs")
        tapVisible(app.buttons["ios-conversation-send"], in: app)
        let bar = app.buttons["ios-goal-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        let step = app.staticTexts["Run the full test suite"]
        XCTAssertTrue(step.waitForExistence(timeout: 8))
        bar.tap()
        let pause = app.buttons["ios-goal-pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        capture("ios-goal-details", in: app)
        pause.tap()
        XCTAssertTrue(pause.waitForNonExistence(timeout: 8))
        XCTAssertTrue(bar.label.contains("Goal paused"))
        bar.tap()
        app.buttons["ios-goal-edit"].tap()
        let field = app.descendants(matching: .any)["ios-goal-objective"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.88)).tap()
        field.typeText(" and zero")
        capture("ios-goal-edit", in: app)
        let save = app.buttons["ios-goal-save"]
        try await control("edit-paused-goal", environment)
        let latest = app.buttons["Load latest goal"].firstMatch
        XCTAssertTrue(latest.waitForExistence(timeout: 12))
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue((field.value as? String)?.contains("and zero") == true)
        capture("ios-goal-conflict", in: app)
        latest.tap()
        XCTAssertTrue(app.staticTexts["Test multiplication with decimals"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["ios-goal-edit"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.88)).tap()
        field.typeText(" and zero")
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 6))
        XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 6))
        tapVisible(save, in: app, horizontal: 0.25)
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        XCTAssertTrue(bar.label.contains("and zero"))
        bar.tap()
        let resume = app.buttons["ios-goal-resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        resume.tap()
        XCTAssertTrue(resume.waitForNonExistence(timeout: 10))
        XCTAssertTrue(bar.label.contains("Pursuing goal"))
        capture("ios-goal-active", in: app)
        bar.tap()
        app.buttons["ios-goal-clear"].tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 10))
        XCTAssertTrue(step.exists)
        app.buttons["ios-conversation-stop"].tap()
    }

    private func toggleProjectPin(_ row: XCUIElement, in app: XCUIApplication) {
        row.swipeRight()
        let action = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label IN %@",
                                                      "ios-project-pin", ["Pin", "Unpin"])).firstMatch
        if action.waitForExistence(timeout: 2) { action.tap() }
    }

    private func exerciseHostIsolation(_ app: XCUIApplication, _ url: String, _ token: String, _ project: String) throws {
        let draft = app.textFields["ios-conversation-draft"]
        let firstText = "Only on the first host"
        let secondText = "Only on the second host"
        func backToProjects() {
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons["ios-new-session"].waitForExistence(timeout: 8))
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons["ios-project-server"].waitForExistence(timeout: 8))
        }
        func openSecondary(_ name: String, _ title: String, _ text: String) {
            let project = app.buttons.matching(identifier: "ios-secondary-project")
                .matching(NSPredicate(format: "label == %@", name)).firstMatch
            XCTAssertTrue(project.waitForExistence(timeout: 12))
            tapVisible(project, in: app, horizontal: 0.32)
            let row = app.staticTexts[title]
            XCTAssertTrue(row.waitForExistence(timeout: 12))
            row.tap()
            XCTAssertTrue(draft.waitForExistence(timeout: 10))
            XCTAssertEqual(draft.value as? String, text)
        }
        draft.tap()
        draft.typeText(firstText)
        backToProjects()
        let firstProject = app.descendants(matching: .any).matching(identifier: "ios-project-row")
            .matching(NSPredicate(format: "label == %@", project)).firstMatch
        let sort = app.segmentedControls["ios-project-sort"]
        XCTAssertTrue(sort.waitForExistence(timeout: 8))
        toggleProjectPin(firstProject, in: app)
        let pinned = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND value == %@", "ios-project-row", "Pinned")).firstMatch
        XCTAssertTrue(pinned.waitForExistence(timeout: 8))
        tapVisible(app.buttons["ios-project-server"], in: app)
        let savedHosts = app.buttons["ios-saved-hosts"]
        for id in ["nuc", "go-rich-2"] {
            let preset = app.buttons["ios-host-preset-\(id)"]
            XCTAssertTrue(preset.waitForExistence(timeout: 5))
            if id == "nuc" { capture("ios-host-presets", in: app) }
            preset.tap()
            let selected = app.buttons["ios-connect-host-\(id)"]
            XCTAssertTrue(selected.waitForExistence(timeout: 5))
            XCTAssertTrue(selected.isSelected)
            XCTAssertFalse(app.textFields["ios-custom-gateway"].exists)
            XCTAssertFalse(app.buttons["ios-connect-submit"].isEnabled)
            XCTAssertTrue(app.secureTextFields["ios-connect-token"].exists)
            savedHosts.tap()
        }
        app.buttons["ios-add-host"].tap()
        let mac = app.buttons["ios-connect-host-mac"]
        XCTAssertTrue(mac.waitForExistence(timeout: 5))
        XCTAssertTrue(mac.isSelected)
        app.buttons["ios-connect-direct"].tap()
        let address = app.textFields["ios-connect-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        address.typeText(url)
        let secret = app.secureTextFields["ios-connect-token"]
        secret.tap()
        secret.typeText(token)
        app.buttons["ios-connect-submit"].tap()
        let second = app.descendants(matching: .any).matching(identifier: "ios-project-row")
            .matching(NSPredicate(format: "label == %@", "Second Calculator")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 15))
        if app.sheets["Save Password?"].waitForExistence(timeout: 5) { dismissPasswordPrompt(in: app) }
        XCTAssertTrue(sort.waitForExistence(timeout: 8))
        XCTAssertFalse(pinned.exists)
        let other = app.staticTexts["Second host calculation"]
        // A delayed system prompt can swallow the tap after sign-in. Retry only
        // navigation while the same project and its toolbar are still visible.
        for _ in 0..<3 {
            dismissPasswordPrompt(in: app)
            guard second.exists && app.buttons["ios-project-server"].exists else { break }
            tapVisible(second, in: app, horizontal: 0.32)
            if other.waitForExistence(timeout: 3) { break }
        }
        XCTAssertTrue(other.waitForExistence(timeout: 10))
        other.tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 10))
        XCTAssertNotEqual(draft.value as? String, firstText)
        draft.tap()
        draft.typeText(secondText)
        backToProjects()
        openSecondary(project, "Check calculator results", firstText)
        backToProjects()
        XCTAssertTrue(pinned.waitForExistence(timeout: 8))
        XCTAssertEqual(pinned.label, project)
        openSecondary("Second Calculator", "Second host calculation", secondText)
    }

    private func exerciseDeliveryRecovery(_ app: XCUIApplication, _ environment: [String: String]) async throws {
        let draft = app.textFields["ios-conversation-draft"]
        let send = app.buttons["ios-conversation-send"]
        let feedback = app.staticTexts["ios-conversation-send-feedback"]
        let media = environment["SPLASH_IOS_RECOVERY_MEDIA"] == "1"
        let attachment = app.buttons["ios-remove-file"]
        if media {
            app.buttons["ios-composer-options"].tap()
            openPhotoLibrary(in: app)
            let photo = app.images["PXGGridLayout-Info"].firstMatch
            XCTAssertTrue(photo.waitForExistence(timeout: 12))
            tapVisible(photo, in: app)
            XCTAssertTrue(attachment.waitForExistence(timeout: 10))
        }
        let text = "Review this calculation"
        draft.tap()
        let intro = app.buttons["Continue"].firstMatch
        if intro.waitForExistence(timeout: 2) { tapVisible(intro, in: app) }
        draft.typeText(text)
        tapVisible(send, in: app)
        XCTAssertTrue(feedback.waitForExistence(timeout: 10))
        XCTAssertEqual(feedback.label, "Fixture rejected this message.")
        XCTAssertEqual(draft.value as? String, text)
        XCTAssertTrue(send.isEnabled)
        if media { XCTAssertTrue(attachment.isEnabled) }
        capture("ios-message-rejected", in: app)
        tapVisible(send, in: app)
        let allow = app.buttons["Allow once"]
        XCTAssertTrue(allow.waitForExistence(timeout: 15))
        try await control("peer", environment)
        XCTAssertTrue(allow.waitForNonExistence(timeout: 10))
        XCTAssertTrue(feedback.waitForExistence(timeout: 10))
        XCTAssertTrue(feedback.label.contains("unconfirmed"))
        XCTAssertEqual(draft.value as? String, text)
        XCTAssertFalse(draft.isEnabled)
        if media { XCTAssertTrue(attachment.exists && !attachment.isEnabled) }
        capture("ios-delivery-unknown", in: app)
        tapVisible(send, in: app)
        let retry = app.buttons["Retry delivery"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        retry.tap()
        XCTAssertTrue(draft.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertNotEqual(draft.value as? String, text)
        XCTAssertFalse(attachment.exists)
        XCTAssertFalse(allow.exists)
        if media {
            let download = app.buttons["ios-download"].firstMatch
            for _ in 0..<4 where !download.isHittable { app.swipeDown() }
            XCTAssertTrue(download.waitForExistence(timeout: 6))
            tapVisible(download, in: app)
            let alert = app.alerts["Cannot download"].firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 10))
            let share = app.buttons["ios-download-share"]
            XCTAssertFalse(share.exists)
            capture("ios-download-error", in: app)
            alert.buttons["Retry"].tap()
            XCTAssertTrue(share.waitForExistence(timeout: 12))
            XCTAssertTrue(app.staticTexts["Photo-1.jpg"].firstMatch.exists)
            capture("ios-download-retry", in: app)
            app.buttons["Preview"].firstMatch.tap()
            // The parent sheet's Done button remains in the AX tree behind Quick Look.
            let preview = app.otherElements["QLPreviewControllerView"].firstMatch
            XCTAssertTrue(preview.waitForExistence(timeout: 10))
            try await Task.sleep(for: .seconds(1))
            capture("ios-download-preview", in: app)
            // Quick Look hides the navigation controls for images. Drag the image
            // down to dismiss it, just as on a physical device.
            let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
            center.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.94)))
            if !preview.waitForNonExistence(timeout: 3) {
                let close = app.buttons["QLOverlayDoneButtonAccessibilityIdentifier"].firstMatch
                if !close.isHittable { center.tap() }
                XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
                close.tap()
                XCTAssertTrue(preview.waitForNonExistence(timeout: 8))
            }
            XCTAssertTrue(share.wait(for: \.isHittable, toEqual: true, timeout: 8))
            app.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(share.waitForNonExistence(timeout: 6))
        }
    }

    private func openPhotoLibrary(in app: XCUIApplication) {
        // iOS 27 can drop the identifier when SwiftUI presents a system menu.
        let item = app.buttons["ios-photo-library"]
        let choice = item.waitForExistence(timeout: 2) ? item : app.buttons["Photo library"]
        XCTAssertTrue(choice.wait(for: \.isHittable, toEqual: true, timeout: 5))
        choice.tap()
    }

    private func exerciseInput(_ app: XCUIApplication, project: XCUIElement) async throws {
        let options = app.buttons["ios-composer-options"]
        let draft = app.textFields["ios-conversation-draft"]
        XCTAssertTrue(options.waitForExistence(timeout: 8))
        options.tap()
        capture("ios-composer-options", in: app)
        openPhotoLibrary(in: app)
        let photo = app.images["PXGGridLayout-Info"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        tapVisible(photo, in: app)
        let remove = app.buttons["ios-remove-file"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10))
        capture("ios-attachment", in: app)
        let text = "Keep this draft.\nSecond line."
        draft.tap()
        draft.typeText(text)
        app.terminate()
        app.launch()
        XCTAssertTrue(project.waitForExistence(timeout: 12))
        project.tap()
        let row = app.buttons["ios-session-row"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 8))
        XCTAssertEqual(draft.value as? String, text)
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 5))
        draft.tap()
        let globe = app.buttons["Next keyboard"].firstMatch
        XCTAssertTrue(globe.waitForExistence(timeout: 4))
        if !app.staticTexts["你"].exists { tapVisible(globe, in: app) }
        let intro = app.buttons["Continue"].firstMatch
        if intro.waitForExistence(timeout: 2) { tapVisible(intro, in: app) }
        let keys = app.keyboards.firstMatch.keys
        XCTAssertTrue(keys["n"].waitForExistence(timeout: 5))
        for key in ["n", "i", "h", "a", "o"] {
            tapVisible(keys[key].firstMatch, in: app)
        }
        capture("ios-pinyin", in: app)
        let candidate = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "你好")).firstMatch
        XCTAssertTrue(candidate.waitForExistence(timeout: 4))
        tapVisible(candidate, in: app)
        XCTAssertTrue((draft.value as? String)?.contains("你好") == true)
        capture("ios-chinese-draft", in: app)
    }

    private func exerciseNewSessions(_ app: XCUIApplication, _ environment: [String: String]) async throws {
        func start(_ fixture: String) async throws {
            try await control(fixture, environment)
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
            let newSession = app.buttons["ios-new-session"]
            XCTAssertTrue(newSession.waitForExistence(timeout: 8))
            // Returning to a list can expose its toolbar before the transition ends.
            // Retry opening the sheet only. Never repeat the create or restore action.
            let create = app.buttons["ios-start-session"]
            let close = app.buttons["Close"]
            for _ in 0..<4 {
                if create.exists || close.exists { break }
                if newSession.isHittable { tapVisible(newSession, in: app) }
                if close.waitForExistence(timeout: 2) { break }
            }
            XCTAssertTrue(create.waitForExistence(timeout: 15))
            if fixture == "history" {
                app.buttons["ios-find-sessions"].tap()
                let item = app.buttons.matching(identifier: "ios-history-item").firstMatch
                XCTAssertTrue(item.waitForExistence(timeout: 15))
                capture("ios-history", in: app)
                item.tap()
                let restore = app.buttons["ios-history-restore"]
                XCTAssertTrue(restore.waitForExistence(timeout: 15))
                capture("ios-restore", in: app)
                restore.tap()
            } else {
                create.tap()
            }
            let draft = app.textFields["ios-conversation-draft"]
            XCTAssertTrue(draft.waitForExistence(timeout: 15))
            if fixture == "history" { return }
            draft.tap()
            if fixture == "permission" {
                let settings = app.buttons["ios-input-settings"]
                XCTAssertTrue(settings.waitForExistence(timeout: 8))
                settings.tap()
                let high = app.segmentedControls.firstMatch.buttons["High"]
                XCTAssertTrue(high.waitForExistence(timeout: 8))
                high.tap()
                XCTAssertTrue(high.wait(for: \.isSelected, toEqual: true, timeout: 8))
                capture("ios-input-settings", in: app)
                app.buttons["Done"].tap()
                XCTAssertTrue(settings.waitForNonExistence(timeout: 3) || settings.isHittable)
                draft.tap()
            }
            draft.typeText("Prepare a report")
            app.buttons["ios-conversation-send"].tap()
        }
        if environment["SPLASH_IOS_LIFECYCLE"] == "1" {
            try await start("history")
            app.buttons["ios-session-menu"].tap()
            app.buttons["ios-session-manage"].tap()
            let refresh = app.buttons["ios-history-refresh"]
            XCTAssertTrue(refresh.waitForExistence(timeout: 12))
            refresh.tap()
            let failure = app.descendants(matching: .any)["ios-history-error"].firstMatch
            XCTAssertTrue(failure.waitForExistence(timeout: 15))
            capture("ios-history-conflict", in: app)
            XCTAssertTrue(failure.label.contains("Disconnect this session") ||
                          failure.label.contains("agent session has changed"), failure.label)
            XCTAssertFalse(refresh.exists)
            app.buttons["ios-history-reload"].tap()
            let disconnect = app.buttons["Disconnect agent"]
            XCTAssertTrue(disconnect.waitForExistence(timeout: 15))
            XCTAssertFalse(refresh.isEnabled)
            disconnect.tap()
            XCTAssertTrue(refresh.wait(for: \.isEnabled, toEqual: true, timeout: 12))
            refresh.tap()
            XCTAssertTrue(app.staticTexts["History refreshed."].waitForExistence(timeout: 15))
            capture("ios-history-management", in: app)
            let review = app.buttons["Fork for review"]
            if !review.isHittable { app.swipeUp() }
            tapVisible(review, in: app)
            XCTAssertTrue(refresh.waitForNonExistence(timeout: 15))
            let draft = app.textFields["ios-conversation-draft"]
            XCTAssertTrue(draft.waitForExistence(timeout: 12))
            XCTAssertTrue((draft.value as? String)?.contains("Review the work") == true)
            capture("ios-review-fork", in: app)
            return
        }
        try await start("question")
        let markdown = app.buttons["ios-choice-markdown"]
        XCTAssertTrue(markdown.waitForExistence(timeout: 15))
        markdown.tap()
        app.buttons["ios-choice-summary"].tap()
        app.buttons["ios-choice-examples"].tap()
        capture("ios-question", in: app)
        let answer = app.buttons["ios-answer"]
        answer.tap()
        XCTAssertTrue(answer.waitForNonExistence(timeout: 8))
        try await start("permission")
        let approve = app.buttons["Allow once"]
        XCTAssertTrue(approve.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Verify the result"].waitForExistence(timeout: 5))
        capture("ios-permission", in: app)
        approve.tap()
        try await Task.sleep(for: .seconds(2))
        let reject = app.buttons["Reject"]
        XCTAssertTrue(reject.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Before"].exists && app.staticTexts["result = 0"].exists)
        XCTAssertTrue(app.staticTexts["After"].exists && app.staticTexts["result = 42"].exists)
        capture("ios-edit-request", in: app)
        reject.tap()
        XCTAssertTrue(reject.waitForNonExistence(timeout: 8))
        try await start("history")
    }

    private func exerciseTeam(_ app: XCUIApplication, _ environment: [String: String]) async throws {
        let image = app.buttons["ios-reply-image"]
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["ios-reply-file"].exists)
        capture("ios-chat-image", in: app)
        image.tap()
        XCTAssertTrue(app.buttons["ios-file-zoom"].waitForExistence(timeout: 8))
        capture("ios-chat-original", in: app)
        app.buttons["ios-review-done"].tap()
        let draft = app.textFields["ios-conversation-draft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.tap()
        let intro = app.buttons["Continue"].firstMatch
        if intro.waitForExistence(timeout: 2) { tapVisible(intro, in: app) }
        draft.typeText("Build and test the dashboard with a team.")
        app.buttons["ios-conversation-send"].tap()
        let team = app.buttons["ios-team-toggle"]
        let frontend = app.buttons["ios-team-member-frontend"]
        let main = app.descendants(matching: .any)["ios-main-activity"].firstMatch
        let history = app.descendants(matching: .any)["ios-team-history"].firstMatch
        func summary(_ text: String, timeout: Double = 10) -> Bool {
            app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "ios-team-toggle", text))
                .firstMatch.waitForExistence(timeout: timeout)
        }
        XCTAssertTrue(team.waitForExistence(timeout: 18))
        // QuickPath may appear only after the first message has been sent.
        if intro.waitForExistence(timeout: 2) {
            tapVisible(intro, in: app)
            XCTAssertTrue(intro.waitForNonExistence(timeout: 4))
        }
        capture("ios-team-start", in: app)
        XCTAssertTrue(summary("2 running · 1 completed"))
        XCTAssertTrue(main.label.contains("npm run test:integration"))
        XCTAssertTrue(app.buttons["ios-team-member-data"].label.contains("Completed"))
        XCTAssertLessThanOrEqual(draft.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        tapVisible(frontend, in: app, horizontal: 0.24)
        XCTAssertTrue(history.waitForExistence(timeout: 4))
        XCTAssertTrue(history.label.contains("Interaction with main agent"))
        capture("ios-team-live", in: app)
        tapVisible(team, in: app, horizontal: 0.2)
        XCTAssertTrue(frontend.waitForNonExistence(timeout: 4))
        try await setFixtureConnected(false, environment: environment)
        XCTAssertTrue(summary("2 unknown · 1 completed"))
        XCTAssertFalse(main.exists)
        capture("ios-team-offline", in: app)
        try await setFixtureConnected(true, environment: environment)
        XCTAssertTrue(summary("2 running · 1 completed"))
        XCTAssertTrue(frontend.exists)
        XCTAssertTrue(summary("3 completed", timeout: 45))
        XCTAssertTrue(frontend.waitForNonExistence(timeout: 5))
        XCTAssertFalse(main.exists)
        tapVisible(team, in: app, horizontal: 0.2)
        XCTAssertTrue(frontend.waitForExistence(timeout: 5))
        tapVisible(frontend, in: app, horizontal: 0.24)
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        XCTAssertTrue(history.label.contains("Completed"))
        capture("ios-team-complete", in: app)
        draft.tap()
        draft.typeText("Explain the calculation.")
        app.buttons["ios-conversation-send"].tap()
        XCTAssertTrue(main.waitForExistence(timeout: 10))
        XCTAssertFalse(team.exists)
        capture("ios-agent-single", in: app)
        app.buttons["ios-conversation-stop"].tap()
    }

    private func setFixtureConnected(_ connected: Bool, environment: [String: String]) async throws {
        try await control(connected ? "reconnect" : "disconnect", environment)
    }

    private func exerciseMobileTools(_ app: XCUIApplication, _ sessions: XCUIElementQuery) {
        func tap(_ name: String) {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), name)
            if !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5), name)
            button.tap()
        }
        XCTAssertEqual(sessions.count, 5)
        capture("ios-recent-five", in: app)
        tap("ios-sessions-more")
        XCTAssertTrue(app.staticTexts["Read the changelog"].waitForExistence(timeout: 5))
        capture("ios-recent-expanded", in: app)
        tap("ios-sessions-less")
        XCTAssertTrue(app.staticTexts["Read the changelog"].waitForNonExistence(timeout: 5))
        sessions.firstMatch.tap()
        tap("ios-session-menu")
        tap("ios-memos")
        let memo = app.buttons["ios-memo-item"].firstMatch
        XCTAssertTrue(memo.waitForExistence(timeout: 12))
        tap("ios-memo-new")
        let editor = app.textViews["ios-memo-content"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        editor.tap()
        editor.typeText("Verify decimal input on a small screen. #release")
        capture("ios-memo-editor", in: app)
        tap("ios-memo-save")
        XCTAssertTrue(memo.waitForExistence(timeout: 10))
        XCTAssertTrue(memo.label.contains("Verify decimal"))
        capture("ios-memos", in: app)
        memo.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        editor.tap()
        editor.typeText(" Ready.")
        tap("ios-memo-save")
        XCTAssertTrue(memo.waitForExistence(timeout: 10))
        XCTAssertTrue(memo.label.contains("Ready"))
        memo.tap()
        tap("ios-memo-delete")
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(memo.waitForExistence(timeout: 10))
        XCTAssertTrue(memo.label.contains("Check rounding"))
        tap("ios-memo-quote")
        let draft = app.descendants(matching: .any)["ios-conversation-draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 6))
        XCTAssertTrue((draft.value as? String)?.contains("Check rounding") == true)
        capture("ios-memo-quote", in: app)
        tap("ios-session-menu")
        tap("ios-session-manage")
        tap("ios-history-archive")
        app.alerts.buttons["Archive session"].tap()
        tap("ios-archive-open")
        let archived = app.buttons.matching(identifier: "ios-archive-item")
        XCTAssertTrue(archived.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(archived.count, 2)
        archived.firstMatch.tap()
        capture("ios-archive-selection", in: app)
        tap("ios-archive-delete")
        app.alerts.buttons["Cancel"].tap()
        XCTAssertEqual(archived.count, 2)
        tap("Select all")
        tap("ios-archive-delete")
        app.alerts.buttons["Delete local copies"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["ios-archive-empty"].firstMatch.waitForExistence(timeout: 10))
        capture("ios-archive-empty", in: app)
    }

    private func control(_ action: String, _ environment: [String: String]) async throws {
        let base = try XCTUnwrap(environment["SPLASH_IOS_CONTROL_URL"].flatMap { URL(string: $0) })
        let token = try XCTUnwrap(environment["SPLASH_IOS_CONTROL_TOKEN"])
        var request = URLRequest(url: base.appending(path: action), timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
    }

    func testGatewaySignInAndRecoverAfterExpiry() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let url = environment["SPLASH_IOS_GATEWAY"] else {
            throw XCTSkip("Set SPLASH_IOS_TINYAUTH to a Tinyauth v5 executable")
        }
        let token = try XCTUnwrap(environment["SPLASH_IOS_GATEWAY_TOKEN"])
        let username = try XCTUnwrap(environment["SPLASH_IOS_GATEWAY_USER"])
        let password = try XCTUnwrap(environment["SPLASH_IOS_GATEWAY_PASSWORD"])
        let totpSeed = try XCTUnwrap(environment["SPLASH_IOS_GATEWAY_TOTP_SEED"])
        let lifetime = try XCTUnwrap(TimeInterval(environment["SPLASH_IOS_GATEWAY_TTL"] ?? ""))
        continueAfterFailure = false

        let app = XCUIApplication()
        app.launchEnvironment["SPLASH_IOS_GATEWAY"] = url
        app.launch()
        let hostButton = app.buttons["ios-project-server"]
        if hostButton.waitForExistence(timeout: 5) {
            hostButton.tap()
            app.buttons["ios-add-host"].tap()
        }
        let gateway = app.buttons["ios-connect-gateway"]
        if gateway.exists { gateway.tap() }
        let mac = app.buttons["ios-connect-host-mac"]
        XCTAssertTrue(mac.waitForExistence(timeout: 15))
        XCTAssertFalse(app.textFields["ios-connect-address"].exists)
        XCTAssertTrue(app.buttons["ios-connect-host-custom"].exists)
        mac.tap()
        XCTAssertTrue(mac.isSelected)
        capture("ios-gateway-connect", in: app)
        let tokenField = app.secureTextFields["ios-connect-token"]
        tokenField.tap()
        tokenField.typeText(token)
        app.buttons["ios-connect-submit"].tap()
        signInToTinyauth(username: username, password: password, totpSeed: totpSeed, captureLogin: true)

        let project = app.descendants(matching: .any)["ios-project-row"].firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 25))
        XCTAssertEqual(project.label, "Gateway Calculator")
        XCTAssertFalse(app.webViews.firstMatch.exists)

        // Relaunch with only the device's stored credentials.
        app.terminate()
        app.launch()
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        XCTAssertEqual(project.label, "Gateway Calculator")
        let otherProject = app.buttons.matching(identifier: "ios-secondary-project").firstMatch
        XCTAssertTrue(otherProject.waitForExistence(timeout: 8))
        capture("ios-gateway-projects", in: app)

        let error = app.descendants(matching: .any)["ios-connect-error"].firstMatch
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(lifetime + 1))
        app.activate()
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        XCTAssertEqual(error.label, "Your session expired. Connect again to continue.")
        XCTAssertFalse(project.exists)
        XCTAssertFalse(tokenField.exists)
        capture("ios-gateway-expired", in: app)

        // The verified host token survives expiry and an app restart.
        app.terminate()
        app.launch()
        let forgetToken = app.buttons["ios-connect-forget-token"]
        XCTAssertTrue(forgetToken.waitForExistence(timeout: 10))
        XCTAssertFalse(tokenField.exists)
        let submit = app.buttons["ios-connect-submit"]
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
        signInToTinyauth(username: username, password: password, totpSeed: totpSeed)
        XCTAssertTrue(project.waitForExistence(timeout: 25))
        XCTAssertEqual(project.label, "Gateway Calculator")
        XCTAssertFalse(app.webViews.firstMatch.exists)

        app.buttons["ios-project-server"].tap()
        let host = app.buttons.matching(identifier: "ios-host").firstMatch
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["ios-host-preset-mac"].exists)
        XCTAssertTrue(app.buttons["ios-host-preset-nuc"].exists)
        XCTAssertTrue(app.buttons["ios-host-preset-go-rich-2"].exists)
        capture("ios-hosts", in: app)
        app.buttons.matching(identifier: "ios-host-forget").firstMatch.tap()
        app.buttons["Forget host"].tap()
        XCTAssertTrue(tokenField.waitForExistence(timeout: 10))
        XCTAssertFalse(submit.isEnabled)
        app.buttons["ios-saved-hosts"].tap()
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "ios-host").count, 1)
        host.tap()
        let original = app.descendants(matching: .any).matching(identifier: "ios-project-row")
            .matching(NSPredicate(format: "label == %@", try XCTUnwrap(environment["SPLASH_IOS_PROJECT_NAME"]))).firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 15))
        XCTAssertFalse(otherProject.exists)
    }

    private func signInToTinyauth(
        username: String, password: String, totpSeed: String, captureLogin: Bool = false
    ) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let consent = springboard.buttons["Continue"]
        if consent.waitForExistence(timeout: 3) { consent.tap() }

        let safari = XCUIApplication(bundleIdentifier: "com.apple.SafariViewService")
        let browser = safari.webViews.firstMatch
        XCTAssertTrue(browser.waitForExistence(timeout: 20))
        let userField = browser.textFields.firstMatch
        XCTAssertTrue(userField.waitForExistence(timeout: 15))
        if captureLogin { capture("ios-gateway-browser-login", in: safari) }
        userField.tap()
        userField.typeText(username)
        let passwordField = browser.secureTextFields.firstMatch
        passwordField.tap()
        passwordField.typeText(password)
        browser.buttons["Login"].tap()

        let codeField = browser.textFields["XXXXXX"]
        XCTAssertTrue(codeField.waitForExistence(timeout: 15))
        codeField.tap()
        if captureLogin { capture("ios-gateway-browser-totp", in: safari) }
        codeField.typeText(oneTimeCode(seed: totpSeed))
    }

    private func oneTimeCode(seed: String) -> String {
        var counter = (UInt64(Date().timeIntervalSince1970) / 30).bigEndian
        let message = withUnsafeBytes(of: &counter) { Data($0) }
        let key = SymmetricKey(data: Data(seed.utf8))
        let digest = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        let offset = Int(digest[digest.count - 1] & 0x0f)
        let number = digest[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return String(format: "%06d", (number & 0x7fffffff) % 1_000_000)
    }

    // Opt in only from the isolated two-host run. Never submit to a regular workspace.
    private func exerciseLiveMatrix(_ app: XCUIApplication, _ environment: [String: String]) throws {
        let host = try XCTUnwrap(environment["SPLASH_IOS_MATRIX"])
        let url = try XCTUnwrap(environment["SPLASH_IOS_URL"])
        guard ["Mac", "NUC"].contains(host), URL(string: url)?.host == "localhost" else {
            XCTFail("Matrix requires a local test host")
            return
        }
        let names = try XCTUnwrap(environment["SPLASH_IOS_MATRIX_AGENTS"]).components(separatedBy: ",")
        for name in names {
            let expected = try XCTUnwrap(environment["SPLASH_IOS_EXPECT_" + name])
            let prefix = "ios-" + host.lowercased() + "-" + name.lowercased()
            let row = app.descendants(matching: .any).matching(identifier: "ios-project-row")
                .matching(NSPredicate(format: "label == %@", host + " " + name)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            dismissPasswordPrompt(in: app)
            tapVisible(row, in: app, horizontal: 0.32)
            if environment["SPLASH_IOS_MATRIX_NEW"] == "1" {
                let display = name == "Claude" ? "Claude Code" : name
                let newSession = app.buttons["ios-new-session"]
                XCTAssertTrue(newSession.waitForExistence(timeout: 10))
                newSession.tap()
                let picker = app.descendants(matching: .any)["ios-agent-picker"].firstMatch
                XCTAssertTrue(picker.waitForExistence(timeout: 15))
                picker.tap()
                let choice = app.buttons[display].firstMatch
                XCTAssertTrue(choice.waitForExistence(timeout: 5))
                choice.tap()
                capture(prefix + "-create", in: app)
                app.buttons["ios-start-session"].tap()
                let draft = app.textFields["ios-conversation-draft"]
                XCTAssertTrue(draft.waitForExistence(timeout: 15))
                draft.tap()
                let intro = app.buttons["Continue"].firstMatch
                if intro.waitForExistence(timeout: 1) { tapVisible(intro, in: app) }
                XCTAssertEqual(draft.value as? String, "Message")
                draft.typeText("Read only sample.txt and reply with its contents. No edits.")
                tapVisible(app.buttons["ios-conversation-send"], in: app)
                XCTAssertTrue(app.staticTexts.matching(identifier: "ios-conversation-user").firstMatch.waitForExistence(timeout: 15))
                app.navigationBars.firstMatch.buttons.firstMatch.tap()
                XCTAssertTrue(newSession.waitForExistence(timeout: 8))
                let created = app.descendants(matching: .any).matching(identifier: "ios-session-row").firstMatch
                XCTAssertTrue(created.waitForExistence(timeout: 8))
                XCTAssertTrue(created.label.contains(display))
                app.navigationBars.firstMatch.buttons.firstMatch.tap()
                XCTAssertTrue(row.waitForExistence(timeout: 10))
                continue
            }
            let sessions = app.descendants(matching: .any).matching(identifier: "ios-session-row")
            if !sessions.firstMatch.waitForExistence(timeout: 4) {
                dismissPasswordPrompt(in: app)
                if row.exists { tapVisible(row, in: app, horizontal: 0.32) }
            }
            XCTAssertTrue(sessions.firstMatch.waitForExistence(timeout: 8))
            XCTAssertEqual(sessions.count, 1)
            let display = name == "Claude" ? "Claude Code" : name
            XCTAssertTrue(sessions.firstMatch.label.contains(display))
            capture(prefix + "-sessions", in: app)
            sessions.firstMatch.tap()
            if name == "Antigravity", let path = environment["SPLASH_IOS_MATRIX_APPROVE_PATH"] {
                let allow = app.buttons.matching(identifier: "ios-permission-option").matching(NSPredicate(format: "label == %@", "Allow")).firstMatch
                XCTAssertTrue(allow.waitForExistence(timeout: 8))
                XCTAssertTrue(app.staticTexts[path].exists)
                XCTAssertTrue(app.staticTexts["result = 0"].exists)
                XCTAssertTrue(app.staticTexts["result = 42"].exists)
                XCTAssertTrue(app.staticTexts["Before"].exists && app.staticTexts["After"].exists)
                capture(prefix + "-approval", in: app)
                allow.tap()
                XCTAssertTrue(allow.waitForNonExistence(timeout: 10))
            }
            let draft = app.textFields["ios-conversation-draft"]
            XCTAssertTrue(draft.waitForExistence(timeout: 10))
            let review = environment["SPLASH_IOS_MATRIX_REVIEW"] == "1"
            let response = app.staticTexts.matching(NSPredicate(format: review ? "label BEGINSWITH %@" : "label CONTAINS %@", review ? "UPDATED" : expected)).firstMatch
            XCTAssertTrue(response.waitForExistence(timeout: 30))
            if review {
                XCTAssertTrue(app.buttons["ios-conversation-stop"].waitForNonExistence(timeout: 30))
            }
            capture(prefix + "-loaded", in: app)
            let activity = app.buttons.matching(identifier: "ios-conversation-activity").element(boundBy: review ? 1 : 0)
            XCTAssertTrue(activity.waitForExistence(timeout: 5))
            activity.tap()
            capture(prefix + "-activity", in: app)
            activity.tap()
            if review {
                app.buttons["ios-session-menu"].tap()
                let changes = app.buttons["ios-changes"]
                XCTAssertTrue(changes.waitForExistence(timeout: 5))
                changes.tap()
                let file = app.descendants(matching: .any).matching(identifier: "ios-review-item").firstMatch
                XCTAssertTrue(file.waitForExistence(timeout: 8))
                XCTAssertTrue(file.label.contains("result.py"))
                file.tap()
                let revised = host == "NUC" && environment["SPLASH_IOS_MATRIX_REVISION"] == "1"
                XCTAssertTrue(app.staticTexts[revised ? "+ result = 43" : "+ result = 42"].waitForExistence(timeout: 8))
                XCTAssertTrue(app.staticTexts[revised ? "- result = 42" : "- result = 0"].exists)
                capture(prefix + "-diff", in: app)
                app.navigationBars.firstMatch.buttons.firstMatch.tap()
                app.buttons["ios-review-done"].tap()
                XCTAssertTrue(app.buttons["ios-review-done"].waitForNonExistence(timeout: 6))
            }
            if environment["SPLASH_IOS_MATRIX_RECONNECT"] == "1" {
                app.buttons["ios-session-menu"].tap()
                app.buttons["ios-session-manage"].tap()
                let reconnect = app.buttons["Reconnect"]
                XCTAssertTrue(reconnect.wait(for: \.isHittable, toEqual: true, timeout: 10))
                capture(prefix + "-disconnected", in: app)
                reconnect.tap()
                let connected = app.buttons["Disconnect agent"]
                XCTAssertTrue(connected.wait(for: \.isHittable, toEqual: true, timeout: 45))
                capture(prefix + "-connected", in: app)
                app.buttons["Done"].tap()
                XCTAssertTrue(connected.waitForNonExistence(timeout: 8))
            }
            draft.tap()
            let intro = app.buttons["Continue"].firstMatch
            if intro.waitForExistence(timeout: 1) { tapVisible(intro, in: app) }
            let settings = app.buttons["ios-input-settings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 6))
            tapVisible(settings, in: app)
            XCTAssertTrue(app.navigationBars["Input settings"].waitForExistence(timeout: 6))
            capture(prefix + "-settings", in: app)
            app.buttons["Done"].tap()
            if environment["SPLASH_IOS_MATRIX_WRITE"] == "1" {
                draft.tap()
                XCTAssertEqual(draft.value as? String, "Message")
                draft.typeText("Edit only result.py to contain result = 42. Do not run commands. Reply with UPDATED.")
                tapVisible(app.buttons["ios-conversation-send"], in: app)
                XCTAssertTrue(app.staticTexts.matching(identifier: "ios-conversation-user").element(boundBy: 1).waitForExistence(timeout: 15))
                capture(prefix + "-submitted", in: app)
            }
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons["ios-new-session"].waitForExistence(timeout: 8))
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
            XCTAssertTrue(row.waitForExistence(timeout: 10))
        }
    }

    private func backInSheet(_ app: XCUIApplication) throws {
        dismissPasswordPrompt(in: app)
        let candidates = app.navigationBars.allElementsBoundByIndex.reversed()
        let back = try XCTUnwrap(candidates.map { $0.buttons.firstMatch }.first { $0.exists && $0.isHittable })
        back.tap()
    }

    private func dismissPasswordPrompt(in app: XCUIApplication) {
        let button = app.sheets["Save Password?"].buttons["Not Now"]
        for _ in 0..<4 {
            guard button.exists else { return }
            guard button.wait(for: \.isHittable, toEqual: true, timeout: 2) else { continue }
            tapVisible(button, in: app)
            if button.waitForNonExistence(timeout: 1) { return }
        }
    }

    private func tapVisible(_ element: XCUIElement, in app: XCUIApplication, horizontal: CGFloat = 0.5) {
        let frame = element.frame
        let window = app.frame
        let point = CGPoint(x: frame.minX + frame.width * horizontal, y: frame.midY)
        XCTAssertTrue(window.contains(point))
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x - window.minX, dy: point.y - window.minY)).tap()
    }

    private func capture(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

final class ReviewDiffTests: XCTestCase {
    func testDistantChangeKeepsHostLineNumbers() throws {
        let prefix = String(repeating: "same\n", count: 4_000)
        let lines = try XCTUnwrap(DiffLine.compare(prefix + "old\n", prefix + "new\n"))
        XCTAssertEqual(lines.map(\.number), ["3998", "3999", "4000", "4001", "4001"])
        XCTAssertEqual(lines.suffix(2).map(\.text), ["- old", "+ new"])
        XCTAssertNil(DiffLine.compare(prefix, String(repeating: "other\n", count: 4_000)))
    }

    func testPairedLineNumbersAndWholeFile() throws {
        let prefix = String(repeating: "first\n", count: 12)
        let suffix = String(repeating: "last\n", count: 12)
        let old = prefix + "remove\nreplace\n" + suffix
        let new = prefix + "added\n" + suffix
        let short = DiffLine.paired(try XCTUnwrap(DiffLine.compare(old, new)))
        let full = DiffLine.paired(try XCTUnwrap(DiffLine.compare(old, new, whole: true)))
        XCTAssertEqual(short.count, 8)
        XCTAssertEqual(full.count, 26)
        XCTAssertEqual(full[12].old?.text, "- remove")
        XCTAssertEqual(full[12].new?.text, "+ added")
        XCTAssertNil(full[13].new)
        XCTAssertEqual(full[14].old?.oldNumber, "15")
        XCTAssertEqual(full[14].new?.newNumber, "14")
        XCTAssertEqual(full.last?.new?.newNumber, "25")
    }

    func testLineBoundaries() {
        XCTAssertEqual(DiffLine.compare("a\n", "a\n")?.count, 0)
        XCTAssertEqual(DiffLine.compare("", "中文\r\n")?.map(\.text), ["+ 中文"])
        XCTAssertEqual(DiffLine.compare("a", "a\n")?.map(\.text), ["- a", "No newline at end of file", "+ a"])
        XCTAssertEqual(DiffLine.compare("a\nb\nc\n", "a\nc\n")?.map(\.text), ["  a", "- b", "  c"])
    }
}
