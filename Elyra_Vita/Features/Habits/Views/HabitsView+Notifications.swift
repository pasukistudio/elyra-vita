import SwiftUI
import UserNotifications

extension HabitsView {
    var deletingAlert: Binding<Bool> {
        Binding(get: { deletingHabit != nil }, set: {
            if !$0 {
                deletingHabit = nil
            }
        })
    }

    var saveErrorPresented: Binding<Bool> {
        Binding(
            get: { saveErrorMessage != nil },
            set: {
                if !$0 {
                    saveErrorMessage = nil
                }
            }
        )
    }

    var notificationPresented: Binding<Bool> {
        Binding(
            get: { notificationMessage != nil },
            set: {
                if !$0 {
                    notificationMessage = nil
                }
            }
        )
    }

    func rescheduleNotifications() async {
        let result = await HabitNotificationService.synchronize(habits: activeHabits, completions: completions)
        if activeHabits.isEmpty {
            return
        }

        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let hintKey = "habits.notificationHintShown"
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            // Der Hinweis erscheint einmal, nicht bei jedem Öffnen.
            if !UserDefaults.standard.bool(forKey: hintKey) {
                UserDefaults.standard.set(true, forKey: hintKey)
                notificationMessage = "Benachrichtigungen sind deaktiviert. Aktiviere sie in den iPhone-"
                    + "Einstellungen, damit Habit-Erinnerungen angezeigt werden."
            }
            return
        }
        UserDefaults.standard.set(false, forKey: hintKey)

        if result.failedCount > 0 {
            notificationMessage = "\(result.failedCount) Erinnerung(en) konnten nicht geplant werden."
        }
    }
}
