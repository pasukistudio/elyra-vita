import SwiftUI
import UserNotifications

extension HabitsView {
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
                notificationMessage = "Mitteilungen sind ausgeschaltet. Schalte sie in den iPhone-Einstellungen ein, "
                    + "damit Erinnerungen an Gewohnheiten erscheinen."
            }
            return
        }
        UserDefaults.standard.set(false, forKey: hintKey)

        if result.failedCount > 0 {
            notificationMessage = "\(result.failedCount) Erinnerung(en) konnten nicht geplant werden."
        }
    }
}
