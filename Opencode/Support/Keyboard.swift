import SwiftUI
import UIKit

extension Notification.Name {
    /// Aviso para que la terminal cierre también su teclado propio cuando se
    /// toca fuera de ella (sin cerrarlo al pulsar sus propias teclas).
    static let dismissTerminalKeyboard = Notification.Name("opencode.dismissTerminalKeyboard")
}

/// Cierra el teclado del sistema.
@MainActor
func dismissKeyboard() {
    // `endEditing` fuerza a cualquier vista de texto de la ventana a soltar el
    // foco; `resignFirstResponder` por sí solo no siempre basta (por ejemplo,
    // la terminal de SwiftTerm).
    let windows = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap(\.windows)

    for window in windows {
        window.endEditing(true)
    }

    UIApplication.shared.sendAction(
        #selector(UIResponder.resignFirstResponder),
        to: nil,
        from: nil,
        for: nil
    )
}

/// Cierra el teclado del sistema y el propio de la terminal.
@MainActor
func dismissAllKeyboards() {
    dismissKeyboard()
    NotificationCenter.default.post(name: .dismissTerminalKeyboard, object: nil)
}

extension View {
    /// Cierra el teclado del sistema con un toque sin bloquear los gestos.
    func dismissKeyboardOnTap() -> some View {
        simultaneousGesture(
            TapGesture().onEnded {
                dismissKeyboard()
            }
        )
    }

    /// Cierra también el teclado propio de la terminal.
    func dismissAllKeyboardsOnTap() -> some View {
        simultaneousGesture(
            TapGesture().onEnded {
                dismissAllKeyboards()
            }
        )
    }

    /// Cierra el teclado al tocar en cualquier sitio que no sea un campo de
    /// texto ni la terminal. Un `TapGesture` de SwiftUI sobre el contenedor
    /// cerraría el teclado también al tocar un campo (y no habría forma de
    /// escribir), así que el gesto vive en la ventana y su delegado ignora los
    /// toques en las vistas que reciben teclado. Se instala una sola vez, en la
    /// raíz de la app.
    func tapOutsideDismissesKeyboard() -> some View {
        background(
            KeyboardTapOutsideDismisser()
                .allowsHitTesting(false)
        )
    }
}

/// Instala un gesto de toque en la ventana mientras esta vista está en la
/// jerarquía. No depende de `onAppear`/`onDisappear`: si la vista llega a una
/// ventana, el gesto se instala; si se va, se retira.
private struct KeyboardTapOutsideDismisser: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = WindowReportingView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.onWindow = { window in
            context.coordinator.attach(to: window)
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if let window = uiView.window {
            context.coordinator.attach(to: window)
        }
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.detach()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class WindowReportingView: UIView {
        var onWindow: ((UIWindow?) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindow?(window)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private weak var gesture: UITapGestureRecognizer?
        private weak var window: UIWindow?

        func attach(to window: UIWindow?) {
            guard let window else {
                detach()
                return
            }

            if self.window === window, gesture != nil { return }

            detach()

            let tap = UITapGestureRecognizer(target: self, action: #selector(handle(_:)))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            window.addGestureRecognizer(tap)

            self.gesture = tap
            self.window = window
        }

        func detach() {
            if let gesture {
                gesture.view?.removeGestureRecognizer(gesture)
            }
            gesture = nil
            window = nil
        }

        @objc private func handle(_ gesture: UITapGestureRecognizer) {
            dismissKeyboard()
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            // Un toque en un campo de texto (o en la terminal, que también
            // recibe teclado) mueve el foco; cerrar el teclado ahí haría
            // imposible escribir.
            !isTextInput(touch.view)
        }

        private func isTextInput(_ view: UIView?) -> Bool {
            var current = view
            while let value = current {
                if value is UITextField
                    || value is UITextView
                    || value is UISearchBar
                    || value is UITextInput
                    || value is UIKeyInput {
                    return true
                }
                current = value.superview
            }
            return false
        }
    }
}
