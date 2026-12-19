import Foundation

struct Release: Decodable {
    let tag_name: String
    let prerelease: Bool
    let draft: Bool

    private static func version(_ text: String) -> [Int]? {
        let pattern = #"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-(alpha|beta|rc)\.([1-9][0-9]*))?"#
        guard let match = text.wholeMatch(of: try! Regex(pattern)) else { return nil }
        let numbers = (1...3).compactMap { match[$0].substring.flatMap { Int($0) } }
        guard numbers.count == 3 else { return nil }
        guard let stage = match[4].substring else { return numbers + [3, 0] }
        guard let index = ["alpha", "beta", "rc"].firstIndex(of: String(stage)),
              let build = match[5].substring.flatMap({ Int($0) }) else { return nil }
        return numbers + [index, build]
    }

    static func newest(in releases: [Release], after installed: String, previews: Bool) -> String? {
        guard var best = version(installed) else { return nil }
        var tag: String?
        for release in releases where !release.draft && release.tag_name.hasPrefix("v") {
            guard let candidate = version(String(release.tag_name.dropFirst())),
                  previews || (!release.prerelease && candidate[3] == 3),
                  best.lexicographicallyPrecedes(candidate) else { continue }
            best = candidate
            tag = release.tag_name
        }
        return tag
    }
}
