import AppKit
import PinfindCore

public enum Application {
    public static func prepareProfile() {
        do {
            try ProfileMigration.prepareForLaunch { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
        } catch {
            _ = NSApplication.shared
            let alert = NSAlert()
            alert.messageText = L10n.text("migration.failed")
            if case ProfileMigration.Failure.previousAppRunning = error {
                alert.informativeText = L10n.text("migration.quitPrevious")
            } else {
                alert.informativeText = L10n.text("migration.checkStorage")
            }
            alert.addButton(withTitle: L10n.text("menu.quit"))
            alert.runModal()
            exit(1)
        }
    }
#if DEBUG
    public static var isWorkflowPreview: Bool {
        Bundle.main.bundleIdentifier == "io.github.kains2866.pinfind.workflow-preview" || CommandLine.arguments.contains("--workflow-demo")
    }
#endif
    public static func run(appExtension: ApplicationExtension? = nil, arguments: [String] = Array(CommandLine.arguments.dropFirst())) {
#if DEBUG
    if isWorkflowPreview || arguments.contains("--workflow-demo") {
        do { try WorkflowDemo.run(); return }
        catch { fputs("Workflow preview: \(error)\n", stderr); exit(1) }
    }
#endif
    if let status = appExtension?.handleLaunch(arguments: arguments) { exit(status) }
    let externalDrives = ExternalDriveCatalog()
#if DEBUG
    var arguments = arguments
    do { try externalDrives.prepareArguments(&arguments); try appExtension?.prepareArguments(&arguments) }
    catch { fputs("Pinfind arguments: \(error)\n", stderr); exit(1) }
    if arguments.contains("--snapshot") {
        // Drive rows in snapshots are display fixtures. Attaching the content
        // provider would try to load the offline sample from the app profile.
        do { try Snapshot.run(arguments, appExtension: appExtension, externalDrives: externalDrives); exit(0) }
        catch { fputs("Pinfind snapshot: \(error)\n", stderr); exit(1) }
    }

#endif
    let app = NSApplication.shared
    AppearancePreferences.shared.apply(to: app)
    SettingsPreferences.register()
    let delegate = AppDelegate(appExtension: appExtension, externalDrives: externalDrives)
    app.delegate = delegate
    app.run()
    }
}
