import Foundation

// Arranque de las comprobaciones internas sin simulador: compila la lógica pura
// de la app y ejecuta `SelfCheck.run()`. Sirve para verificar en el Mac los
// parsers y la serialización; la interfaz sí necesita el simulador o un iPhone.
//
//   swiftc -o /tmp/opencode-selfcheck \
//     Opencode/Models/ConnectionSettings.swift \
//     Opencode/Models/Tab.swift \
//     Opencode/Models/ChatModels.swift \
//     Opencode/Models/ServerPairing.swift \
//     Opencode/Store/WorkspacePersistence.swift \
//     Opencode/Networking/EventStream.swift \
//     Opencode/Support/JSONValue.swift \
//     Opencode/Support/SelfCheck.swift \
//     Opencode/Browser/BrowserURL.swift \
//     Opencode/Terminal/TerminalKeyTable.swift \
//     Docs/selfcheck/main.swift
//   /tmp/opencode-selfcheck

let results = SelfCheck.run()
var failures = 0

for result in results {
    if result.passed {
        print("ok    \(result.name)")
    } else {
        failures += 1
        print("FALLO \(result.name) — \(result.detail)")
    }
}

print("")
print("\(results.count - failures)/\(results.count) comprobaciones correctas")

exit(failures == 0 ? 0 : 1)
