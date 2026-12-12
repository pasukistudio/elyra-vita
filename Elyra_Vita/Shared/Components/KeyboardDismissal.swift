import SwiftUI
import UIKit

// MARK: - KeyboardDismissal

/// Schließt die Tastatur überall in der App einheitlich:
/// - ein Tipp außerhalb eines Eingabefelds,
/// - die Eingabetaste (Return) in einzeiligen Feldern,
/// - Wischen in Listen und Formularen (siehe `scrollDismissesKeyboard`).
///
/// Die Lösung hängt am Fenster statt an jedem der vielen Felder. Der Tipp wird
/// nicht abgefangen, Knöpfe und Zeilen reagieren also weiter normal.
@MainActor
enum KeyboardDismissal {
    private static let handler = Handler()
    private static var installedWindows = NSHashTable<UIWindow>.weakObjects()
    private static var observing = false

    /// Richtet alles ein; mehrfaches Aufrufen schadet nicht.
    static func install() {
        guard !observing else { return }
        observing = true

        // Eingabetaste: Das Feld meldet "Return" als Steuerereignis.
        NotificationCenter.default.addObserver(
            forName: UITextField.textDidBeginEditingNotification, object: nil, queue: .main
        ) { notification in
            guard let field = notification.object as? UITextField else { return }
            MainActor.assumeIsolated {
                field.removeTarget(handler, action: #selector(Handler.resign(_:)), for: .editingDidEndOnExit)
                field.addTarget(handler, action: #selector(Handler.resign(_:)), for: .editingDidEndOnExit)
                addDoneBar(to: field)
            }
        }

        // Tipp außerhalb: an jedes Fenster der App hängen, auch an später entstehende.
        NotificationCenter.default.addObserver(
            forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { notification in
            guard let window = notification.object as? UIWindow else { return }
            MainActor.assumeIsolated { attach(to: window) }
        }
        for scene in UIApplication.shared.connectedScenes {
            for window in (scene as? UIWindowScene)?.windows ?? [] {
                attach(to: window)
            }
        }
    }

    /// Zahlentastaturen haben keine Eingabetaste: eine "Fertig"-Leiste schließt sie.
    private static func addDoneBar(to field: UITextField) {
        let numericTypes: [UIKeyboardType] = [.decimalPad, .numberPad, .phonePad]
        guard numericTypes.contains(field.keyboardType), field.inputAccessoryView == nil else { return }
        let bar = UIToolbar()
        bar.sizeToFit()
        bar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "Fertig", style: .prominent, target: handler, action: #selector(Handler.doneTapped)),
        ]
        field.inputAccessoryView = bar
        field.reloadInputViews()
    }

    private static func attach(to window: UIWindow) {
        guard !installedWindows.contains(window) else { return }
        installedWindows.add(window)
        let recognizer = UITapGestureRecognizer(target: handler, action: #selector(Handler.tapped(_:)))
        // Der Tipp geht ungehindert weiter an Knöpfe und Zeilen.
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        recognizer.delegate = handler
        window.addGestureRecognizer(recognizer)
    }

    // MARK: - Handler

    @MainActor
    final class Handler: NSObject, UIGestureRecognizerDelegate {
        @objc func doneTapped() {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }

        @objc func resign(_ sender: UIResponder) {
            sender.resignFirstResponder()
        }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            recognizer.view?.window?.endEditing(true)
            // Zweiter Weg: das System fragt den aktuellen Fokus selbst nach Abgabe.
            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
            )
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // Ein Tipp in ein Eingabefeld soll die Tastatur nicht schließen.
            var view = touch.view
            while let current = view {
                if current is UITextField || current is UITextView || current is UISearchBar {
                    return false
                }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(
            _: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}

