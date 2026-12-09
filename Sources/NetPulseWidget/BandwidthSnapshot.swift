import Foundation
import SwiftUI

struct RGBColor: Codable, Equatable {
    var red: Double
    var green: Double
    var blue: Double

    static let defaultDownload = RGBColor(red: 0.19, green: 0.84, blue: 0.36)  // #30D65C
    static let defaultUpload = RGBColor(red: 1.00, green: 0.72, blue: 0.36)    // #FFB85C
    static let defaultBackground = RGBColor(red: 0.09, green: 0.095, blue: 0.105) // #17181B

    /// Perceived relative luminance (0 = black, 1 = white)
    var luminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    var swiftUIColor: Color {
        Color(red: red, green: green, blue: blue)
    }

    var hexString: String {
        let r = Int(round(min(max(red, 0), 1) * 255))
        let g = Int(round(min(max(green, 0), 1) * 255))
        let b = Int(round(min(max(blue, 0), 1) * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

struct HeavyAppSnapshot: Codable, Equatable {
    var name: String
    var speedMBps: Double
    var iconPNGData: Data?
}

struct BandwidthSnapshot: Codable {
    var downloadMBps: Double
    var uploadMBps: Double
    var downloadHistory: [Double]
    var uploadHistory: [Double]
    var ceilingMBps: Double
    var sessionCount: Int
    var sessionLabel: String
    var interfaceName: String
    var updatedAt: Date
    var heavyUpload: HeavyAppSnapshot?
    var heavyDownload: HeavyAppSnapshot?
    var uploadColor: RGBColor?
    var downloadColor: RGBColor?
    var enableGlassEffect: Bool?
    var followSystemTransparency: Bool?
    var backgroundColor: RGBColor?
    var backgroundOpacity: Double?

    static var sharedDirectoryURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("NetPulseWidget", isDirectory: true)
    }

    static var sharedFileURL: URL {
        sharedDirectoryURL.appendingPathComponent("snapshot.json")
    }

    func saveToSharedLocation() {
        let dir = Self.sharedDirectoryURL
        let file = Self.sharedFileURL
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(self)
            try data.write(to: file, options: .atomic)
        } catch {
            // Ignore non-fatal snapshot persistence errors
        }
    }

    static func loadFromSharedLocation(maxAgeSeconds: TimeInterval = 300) -> BandwidthSnapshot? {
        let file = sharedFileURL
        guard let data = try? Data(contentsOf: file) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(BandwidthSnapshot.self, from: data) else {
            return nil
        }
        if Date().timeIntervalSince(snapshot.updatedAt) > maxAgeSeconds {
            return nil
        }
        return snapshot
    }
}

struct HeavyMemoryAppSnapshot: Codable, Equatable {
    var name: String
    var memoryGB: Double
    var iconPNGData: Data?
    var pid: Int32? = nil
}

struct MemorySnapshot: Codable {
    var totalGB: Double
    var usedGB: Double
    var freeGB: Double
    var usedPercent: Double
    var pressurePercent: Double
    var usedHistory: [Double]
    var pressureHistory: [Double]
    var topApp: HeavyMemoryAppSnapshot?
    var memoryUsedColor: RGBColor?
    var memoryPressureColor: RGBColor?
    var enableGlassEffect: Bool?
    var followSystemTransparency: Bool?
    var backgroundColor: RGBColor?
    var backgroundOpacity: Double?
    var updatedAt: Date

    static var sharedFileURL: URL {
        BandwidthSnapshot.sharedDirectoryURL.appendingPathComponent("memory_snapshot.json")
    }

    func saveToSharedLocation() {
        let dir = BandwidthSnapshot.sharedDirectoryURL
        let file = Self.sharedFileURL
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(self)
            try data.write(to: file, options: .atomic)
        } catch {
            // Ignore non-fatal snapshot persistence errors
        }
    }

    static func loadFromSharedLocation(maxAgeSeconds: TimeInterval = 300) -> MemorySnapshot? {
        let file = sharedFileURL
        guard let data = try? Data(contentsOf: file) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(MemorySnapshot.self, from: data) else {
            return nil
        }
        if Date().timeIntervalSince(snapshot.updatedAt) > maxAgeSeconds {
            return nil
        }
        return snapshot
    }
}
