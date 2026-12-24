import Foundation
import SwiftUI

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        var value: UInt64 = 0
        Scanner(string: s).scanHexInt64(&value)
        if s.count == 6 {
            self.init(red: Double((value >> 16) & 0xFF) / 255.0,
                      green: Double((value >> 8) & 0xFF) / 255.0,
                      blue: Double(value & 0xFF) / 255.0)
        } else if s.count == 8 {
            self.init(red: Double((value >> 24) & 0xFF) / 255.0,
                      green: Double((value >> 16) & 0xFF) / 255.0,
                      blue: Double((value >> 8) & 0xFF) / 255.0,
                      opacity: Double(value & 0xFF) / 255.0)
        } else {
            self.init(red: 0.0, green: 117.0 / 255.0, blue: 222.0 / 255.0)
        }
    }
}
