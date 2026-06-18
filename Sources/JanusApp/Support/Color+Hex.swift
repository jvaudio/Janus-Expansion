import SwiftUI

extension Color {
    init(hex: String) {
        var trimmed = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if trimmed.count == 3 {
            trimmed = String(trimmed.flatMap { [$0, $0] })
        }

        guard trimmed.count == 6 else {
            self.init(red: 0.49, green: 0.43, blue: 1.0)
            return
        }

        var value: UInt64 = 0
        guard Scanner(string: trimmed).scanHexInt64(&value) else {
            self.init(red: 0.49, green: 0.43, blue: 1.0)
            return
        }

        let red = Double((value >> 16) & 0xFF) / 255
        let green = Double((value >> 8) & 0xFF) / 255
        let blue = Double(value & 0xFF) / 255
        self.init(red: red, green: green, blue: blue)
    }
}
