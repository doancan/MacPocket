import MacPocketProcesses

extension ProcessesHost {
    /// The app services the Task Manager talks to: whether notifications work and asking for them.
    static var app: ProcessesHost {
        ProcessesHost(notificationsAvailable: { PocketAlertNotifier.isAvailable },
                      requestNotificationAuthorization: { await PocketAlertNotifier.requestAuthorization() })
    }
}

extension PocketModel: ProcessListSource {}
