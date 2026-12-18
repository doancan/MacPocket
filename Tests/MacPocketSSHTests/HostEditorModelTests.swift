import Foundation
import SSHConfigKit
import Testing
@testable import MacPocketSSH

@MainActor
struct HostEditorModelTests {
    private func model(_ tmp: TempDir, _ config: String) -> AppModel {
        makeTestModel(tmp, config: config)
    }

    @Test func populatesFieldsFromEntry() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web w2\n  hostname 10.0.0.1\n  User deploy\n  IdentityFile ~/.ssh/a\n  IdentityFile ~/.ssh/b\n  ServerAliveInterval 30\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        #expect(editor.aliasText == "web w2")
        #expect(editor.fields["HostName"] == "10.0.0.1")
        #expect(editor.fields["User"] == "deploy")
        #expect(editor.fields["Port"] == "")
        #expect(editor.identityFiles == ["~/.ssh/a", "~/.ssh/b"])
        #expect(editor.otherOptions == [DraftDirective(key: "ServerAliveInterval", value: "30")])
    }

    @Test func editingAFieldWritesOnlyThatLine() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n\thostname  old # prod\n  User deploy\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        editor.fields["HostName"] = "new.example"
        #expect(editor.commit())
        #expect(app.store.document.render() == "Host web\n\thostname  new.example # prod\n  User deploy\n")
        #expect(app.store.hasUnsavedChanges)
    }

    @Test func renamingFollowsTheItem() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n  User u\nHost db\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        editor.aliasText = "web-prod"
        #expect(editor.commit())
        #expect(editor.item == .host(alias: "web-prod", occurrence: 0))
        #expect(app.store.document.hosts.map(\.alias) == ["web-prod", "db"])
    }

    @Test func secondOfDuplicateAliasesIsEditedInPlace() throws {
        let tmp = try TempDir()
        let original = "Host web\n  HostName one\nHost web\n  HostName two\n"
        let app = model(tmp, original)
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 1), store: app.store, homeDirectory: tmp.url))
        #expect(editor.fields["HostName"] == "two")

        // An exact duplicate that already exists never blocks editing the block.
        editor.fields["HostName"] = "three"
        #expect(editor.commit())
        #expect(app.store.document.render() == "Host web\n  HostName one\nHost web\n  HostName three\n")
        editor.fields["HostName"] = "two"
        #expect(editor.commit())

        // Renaming resolves it; only the second block changes.
        editor.aliasText = "web-2"
        editor.fields["HostName"] = "three"
        #expect(editor.commit())
        #expect(app.store.document.render() == "Host web\n  HostName one\nHost web-2\n  HostName three\n")
        #expect(editor.item == .host(alias: "web-2", occurrence: 0))
    }

    @Test func blockingIssuesPreventWrites() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n  User u\nHost db\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))

        editor.fields["Port"] = "99999"
        #expect(!editor.commit())
        #expect(editor.issues == [.invalidPort("99999")])

        editor.fields["Port"] = ""
        editor.aliasText = "db"
        #expect(!editor.commit())
        #expect(editor.issues == [.duplicateAlias("db")])
        #expect(app.store.document.render() == "Host web\n  User u\nHost db\n")
    }

    @Test func pastedLineBreakIsBlocked() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n  User u\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        editor.fields["User"] = "x\nHost evil"
        #expect(!editor.commit())
        #expect(editor.issues.contains(.controlCharacter("User")))
        #expect(app.store.document.render() == "Host web\n  User u\n")
    }

    @Test func missingIdentityFileIsOnlyAWarning() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        editor.identityFiles = ["~/.ssh/missing"]
        #expect(editor.commit())
        #expect(editor.issues == [.identityFileMissing("~/.ssh/missing")])
        #expect(app.store.document.render() == "Host web\n    IdentityFile ~/.ssh/missing\n")
    }

    @Test func otherOptionsAndEmptyRows() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n  ServerAliveInterval 30\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        editor.otherOptions = [DraftDirective(key: "ServerAliveInterval", value: "60"), DraftDirective(key: "", value: "")]
        #expect(editor.commit())
        #expect(app.store.document.render() == "Host web\n  ServerAliveInterval 60\n")
    }

    @Test func forwardAgentEmptyMeansUnset() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n  ForwardAgent yes\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        #expect(editor.fields["ForwardAgent"] == "yes")
        editor.fields["ForwardAgent"] = ""
        #expect(editor.commit())
        #expect(app.store.document.render() == "Host web\n")
    }

    @Test func staleFormIsNotWrittenOverChangedBlock() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n  User u\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        try app.store.apply { $0 = ConfigDocument(parsing: "Host web\n  User other\n") }
        editor.fields["HostName"] = "x"
        #expect(!editor.commit())
        #expect(editor.isStale)
        #expect(editor.hasPendingChanges)
        #expect(app.store.document.render() == "Host web\n  User other\n")
    }

    @Test func consecutiveCommitsSucceedAndFailureClears() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n  User u\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        editor.fields["Port"] = "99999"
        #expect(!editor.commit())
        editor.fields["Port"] = ""
        editor.fields["User"] = "v"
        #expect(editor.commit())
        #expect(editor.failure == nil)
        editor.fields["Port"] = "22"
        #expect(editor.commit())
        #expect(!editor.isStale)
        #expect(app.store.document.render().contains("User v") && app.store.document.render().contains("Port 22"))
    }

    @Test func nonHostItemsHaveNoEditor() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Match all\n")
        #expect(HostEditorModel(item: .match(index: 0), store: app.store, homeDirectory: tmp.url) == nil)
    }

    @Test func identityFileExistence() throws {
        let tmp = try TempDir()
        try tmp.file(".ssh/id_ok", "")
        #expect(HostEditorModel.identityFileExists("~/.ssh/id_ok", home: tmp.url))
        #expect(!HostEditorModel.identityFileExists("~/.ssh/nope", home: tmp.url))
        #expect(HostEditorModel.identityFileExists(tmp.url.appending(path: ".ssh/id_ok").path, home: tmp.url))
        // The same rules as the sidebar's lint: relative to home, `${HOME}` expanded, `%` tokens not checked.
        #expect(!HostEditorModel.identityFileExists("relative/key", home: tmp.url))
        #expect(HostEditorModel.identityFileExists("${HOME}/.ssh/id_ok", home: tmp.url))
        #expect(HostEditorModel.identityFileExists("~/.ssh/id_%h", home: tmp.url))
    }

    @Test func renameCallsOnItemChangeExactlyOnce() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n  User u\nHost db\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        var received: [SidebarItem] = []
        editor.onItemChange = { received.append($0) }
        editor.aliasText = "web-prod"
        #expect(editor.commit())
        #expect(received == [.host(alias: "web-prod", occurrence: 0)])
        // An edit that keeps the identity does not call back.
        editor.fields["HostName"] = "x"
        #expect(editor.commit())
        #expect(received.count == 1)
    }

    @Test func hasPendingChangesTracksBlockedCommits() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n  User u\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        #expect(!editor.hasPendingChanges)
        editor.fields["Port"] = "99999"
        #expect(!editor.commit())
        #expect(editor.hasPendingChanges)
        editor.fields["Port"] = "22"
        #expect(editor.commit())
        #expect(!editor.hasPendingChanges)
        // Reverting a blocked edit back to the baseline is not pending either.
        editor.fields["Port"] = "99999"
        #expect(!editor.commit())
        editor.fields["Port"] = "22"
        #expect(editor.commit())
        #expect(!editor.hasPendingChanges)
    }

    @Test func vanishedHostKeepsTypedEditsPending() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n  User u\n")
        let item = SidebarItem.host(alias: "web", occurrence: 0)
        let editor = try #require(app.editor(for: item))
        editor.fields["Port"] = "2200"
        try app.store.apply { try $0.removeHost(at: $0.hosts[0].headerLine) }
        #expect(!editor.commit())
        #expect(editor.failure as? ConfigEditError == .hostNotFound(-1))
        #expect(editor.hasPendingChanges)
        #expect(app.hasPendingFormEdits)
    }

    // MARK: repeated single-value directives (2A-10) and field keys in "Other options" (2A-11)

    @Test func repeatedUserIsShownInOtherOptionsAndSurvivesAnEdit() throws {
        let tmp = try TempDir()
        let original = "Host web\n  User a\n  HostName h\n  User b\n  Port 22\n"
        let app = model(tmp, original)
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        #expect(editor.fields["User"] == "a")
        #expect(editor.otherOptions == [DraftDirective(key: "User", value: "b")])
        #expect(editor.issues.contains(.duplicateFieldKey("User")))   // explained as soon as the form opens
        #expect(!editor.hasBlockingIssues)

        // Nothing edited: the round trip is lossless.
        #expect(editor.commit())
        #expect(app.store.document.render() == original)

        // Editing another field keeps both User lines, once each.
        editor.fields["Port"] = "2222"
        #expect(editor.commit())
        #expect(app.store.document.render() == "Host web\n  User a\n  HostName h\n  User b\n  Port 2222\n")

        // Editing the first value changes only that line; the extra stays.
        editor.fields["User"] = "c"
        #expect(editor.commit())
        #expect(app.store.document.render() == "Host web\n  User c\n  HostName h\n  User b\n  Port 2222\n")

        // Removing the extra from "Other options" removes only that line.
        editor.otherOptions.removeAll()
        #expect(editor.commit())
        #expect(app.store.document.render() == "Host web\n  User c\n  HostName h\n  Port 2222\n")
    }

    /// Swapping the field value and the "Other options" value does NOT reorder the file: updateHost pairs
    /// equal values first, so both lines stay where they are and ssh still uses the first one in the file.
    /// That is why the warning says "the first one in the file", not "the value in the field".
    @Test func swappingRepeatedValuesLeavesFileOrderUnchanged() throws {
        let tmp = try TempDir()
        let original = "Host web\n  User a\n  User b\n"
        let app = model(tmp, original)
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        editor.fields["User"] = "b"
        editor.otherOptions = [DraftDirective(key: "User", value: "a")]
        #expect(editor.commit())
        #expect(app.store.document.render() == original)
        #expect(editor.issues.contains(.duplicateFieldKey("User")))
    }

    @Test func repeatedLowercasedKeyKeepsItsSpelling() throws {
        let tmp = try TempDir()
        let original = "Host web\n  port 22\n  Port 23\n  Port 24\n"
        let app = model(tmp, original)
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        #expect(editor.fields["Port"] == "22")
        #expect(editor.otherOptions.map(\.value) == ["23", "24"])
        #expect(editor.commit())
        #expect(app.store.document.render() == original)
        editor.fields["HostName"] = "h"
        #expect(editor.commit())
        #expect(app.store.document.render() == original + "  HostName h\n")
    }

    @Test func fieldKeyTypedInOtherOptionsIsKeptOnceWithAWarning() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n  Port 22\n  IdentityFile ~/.ssh/a\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        #expect(editor.issues.isEmpty)
        editor.otherOptions.append(DraftDirective(key: "Port", value: "2200"))
        #expect(editor.commit())   // a warning, not a block
        #expect(editor.issues.contains(.duplicateFieldKey("Port")))
        #expect(!editor.hasBlockingIssues)
        #expect(app.store.document.render() == "Host web\n  Port 22\n  IdentityFile ~/.ssh/a\n  Port 2200\n")

        // Committing again changes nothing (no duplicate, no loss), and a reopened form shows both values.
        #expect(editor.commit())
        #expect(app.store.document.render() == "Host web\n  Port 22\n  IdentityFile ~/.ssh/a\n  Port 2200\n")
        let reopened = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        #expect(reopened.fields["Port"] == "22")
        #expect(reopened.otherOptions == [DraftDirective(key: "Port", value: "2200")])
        #expect(reopened.identityFiles == ["~/.ssh/a"])
    }

    @Test func fieldKeyInOtherOptionsWithEmptyFieldIsNotAWarning() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n  User u\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        editor.otherOptions.append(DraftDirective(key: "Port", value: "2200"))
        #expect(editor.commit())
        #expect(editor.issues.isEmpty)
        #expect(app.store.document.render() == "Host web\n  User u\n  Port 2200\n")
    }

    @Test func quotedPatternWithSpaceSurvivesUnrelatedEdits() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host \"my host\" other\n  User u\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "my host", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        #expect(editor.aliasText == "\"my host\" other")
        editor.fields["User"] = "v"
        #expect(editor.commit())
        #expect(app.store.document.render() == "Host \"my host\" other\n  User v\n")

        editor.aliasText = "\"my host\" renamed"
        #expect(editor.commit())
        #expect(app.store.document.hosts[0].patterns == ["my host", "renamed"])
    }

    @Test func servicePortNameDoesNotBlockEditing() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n  Port ssh\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        editor.fields["User"] = "deploy"
        #expect(editor.commit())
        #expect(app.store.document.render() == "Host web\n  Port ssh\n  User deploy\n")
    }

    @Test func typingAHashThatStartsACommentIsBlockedAndNeverStacksComments() throws {
        let tmp = try TempDir()
        let app = model(tmp, "Host web\n  LocalCommand x\n")
        let editor = try #require(HostEditorModel(item: .host(alias: "web", occurrence: 0), store: app.store, homeDirectory: tmp.url))
        for value in ["x #", "x #b", "x #bc"] {
            editor.otherOptions[0].value = value
            editor.commit()
        }
        #expect(editor.issues == [.valueStartsComment("LocalCommand")])
        #expect(editor.hasBlockingIssues)
        #expect(app.store.document.render() == "Host web\n  LocalCommand x\n")

        editor.otherOptions[0].value = "x \"#bc\""
        #expect(editor.commit())
        #expect(app.store.document.render() == "Host web\n  LocalCommand x \"#bc\"\n")
    }
}
