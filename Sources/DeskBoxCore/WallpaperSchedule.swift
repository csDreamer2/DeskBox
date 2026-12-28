import Foundation
import ImageIO

/// Read the small Apple desktop plist attached to HEIF image zero. Only decode
/// the selected frame, never the whole sequence of full-resolution pictures.
struct WallpaperSchedule: Sendable {
    private struct Metadata: Decodable {
        struct Pair: Decodable {
            let l: Int
            let d: Int
        }
        struct Solar: Decodable {
            let i: Int
            let a: Double
            let z: Double
        }
        struct Timed: Decodable {
            let i: Int
            let t: Double
        }
        let si: [Solar]?
        let ti: [Timed]?
        let ap: Pair?
        let l: Int?
        let d: Int?
    }

    private struct Step: Sendable {
        let time: Double
        let index: Int
    }
    private var steps: [Step] = []
    private let light: Int
    private let dark: Int

    static func read(_ source: CGImageSource) -> Self? {
        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return nil }
        for key in ["apple_desktop:solar", "apple_desktop:h24", "apple_desktop:apr"] {
            guard
                let value = CGImageMetadataCopyStringValueWithPath(metadata, nil, key as CFString) as String?,
                value.utf8.count <= 262144,
                let data = Data(base64Encoded: value, options: .ignoreUnknownCharacters),
                let schedule = Self(data: data, count: CGImageSourceGetCount(source))
            else { continue }
            return schedule
        }
        return nil
    }

    init?(data: Data, count: Int) {
        guard count > 0, let info = try? PropertyListDecoder().decode(Metadata.self, from: data) else {
            return nil
        }
        let valid = 0..<count
        let day = info.ap?.l ?? info.l ?? -1
        let night = info.ap?.d ?? info.d ?? -1
        light = valid.contains(day) ? day : 0
        dark = valid.contains(night) ? night : light

        if let timed = info.ti {
            steps = timed.compactMap {
                guard valid.contains($0.i), (0.0..<1.0).contains($0.t) else { return nil }
                return Step(time: $0.t, index: $0.i)
            }
        }
        if steps.isEmpty, let solar = info.si {
            // Approximate local solar time without requesting location. Project
            // altitude/azimuth onto the east-up plane: dawn is 06:00, noon 12:00.
            let samples: [Step] = solar.compactMap { item in
                guard valid.contains(item.i), (-90...90).contains(item.a), (0...360).contains(item.z) else {
                    return nil
                }
                let altitude = item.a * .pi / 180
                let east = cos(altitude) * sin(item.z * .pi / 180)
                let time = 0.5 - atan2(east, sin(altitude)) / (2 * .pi)
                return Step(time: time, index: item.i)
            }.sorted { $0.time < $1.time }
            // Solar entries are sample positions, not start times. Change to
            // the nearest sample halfway between consecutive positions.
            for (i, sample) in samples.enumerated() {
                let previous = i > 0 ? samples[i - 1].time : samples[samples.count - 1].time - 1
                let boundary = (previous + sample.time) / 2
                steps.append(Step(time: boundary < 0 ? boundary + 1 : boundary, index: sample.index))
            }
        }
        guard !steps.isEmpty || valid.contains(day) || valid.contains(night) else { return nil }
        steps.sort { $0.time < $1.time }
    }

    func select(at date: Date, darkAppearance: Bool, calendar: Calendar = .current) -> (
        index: Int, next: Date?
    ) {
        guard let last = steps.last else { return (darkAppearance ? dark : light, nil) }
        let clock = calendar.dateComponents([.hour, .minute, .second], from: date)
        let seconds = (clock.hour ?? 0) * 3600 + (clock.minute ?? 0) * 60 + (clock.second ?? 0)
        let now = Double(seconds) / 86400
        let current = steps.last(where: { $0.time <= now }) ?? last
        let next =
            steps.first { $0.time > now && $0.index != current.index }
            ?? steps.first { $0.index != current.index }
        guard let next else { return (current.index, nil) }
        let target = min(86399, Int(ceil(next.time * 86400)))
        let change = calendar.nextDate(
            after: date,
            matching: DateComponents(hour: target / 3600, minute: target / 60 % 60, second: target % 60),
            matchingPolicy: .nextTime)
        return (current.index, change)
    }
}
