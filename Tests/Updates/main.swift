import Foundation

func newest(_ tags: [String], installed: String = "0.1.0-alpha.2", previews: Bool = false) -> String? {
    let releases = tags.map { Release(tag_name: $0, prerelease: false, draft: false) }
    return Release.newest(in: releases, after: installed, previews: previews)
}

precondition(newest(["v0.1.0-alpha.1", "v0.1.0-alpha.2"], previews: true) == nil)
precondition(newest(["v0.1.0-alpha.10", "v0.1.0-alpha.3"], previews: true) == "v0.1.0-alpha.10")
precondition(newest(["v0.1.0", "v0.2.0-beta.1"]) == "v0.1.0")
precondition(newest(["v0.1.0", "v0.2.0-beta.1"], previews: true) == "v0.2.0-beta.1")
precondition(newest(["v1.0.0-rc.2", "v1.0.0", "v1.0.0-beta.9"], installed: "1.0.0", previews: true) == nil)
precondition(newest(["v0.9.0", "v0.10.0", "v01.0.1", "v2.0", "v3.0.0-unknown"]) == "v0.10.0")
precondition(Release.newest(in: [
    Release(tag_name: "v2.0.0", prerelease: true, draft: false),
    Release(tag_name: "v3.0.0", prerelease: false, draft: true)
], after: "1.0.0", previews: false) == nil)
print("Update ordering and channel checks passed")
