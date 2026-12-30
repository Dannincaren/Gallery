import Foundation
import GalleryCore

final class ReleaseTests {
    func testArchitectureSelection() throws {
        let arm = "Gallery-macOS-arm64.zip", intel = "Gallery-macOS-x86_64.zip"
        let page = "https://github.com/owner/Gallery/releases/tag/v1.2.0"
        let base = "https://github.com/owner/Gallery/releases/download/v1.2.0/"
        let a = String(repeating: "a", count: 64), b = String(repeating: "b", count: 64)
        let sums = Data("\(b) *\(intel)\n\(a)  \(arm)\n".utf8)
        func release(_ names: [String], _ arch: GalleryUpdateArchitecture?) throws -> GalleryRelease {
            let assets = (names + ["SHA256SUMS.txt"]).map { name -> [String: Any] in
                ["name": name, "size": 1024, "state": "uploaded", "browser_download_url": base + name]
            }
            let json = try JSONSerialization.data(withJSONObject: ["tag_name": "v1.2.0", "html_url": page,
                "draft": false, "prerelease": false, "assets": assets])
            return try GalleryRelease(data: json, architecture: arch)
        }
        for arch in GalleryUpdateArchitecture.allCases {
            let (expected, other, digest) = arch == .arm64 ? (arm, intel, a) : (intel, arm, b)
            let package = try require(release([other, expected], arch).package)
            expectEqual(package.archive.url.absoluteString, base + expected)
            expectEqual(try package.checksum(in: sums), digest)
            expectThrows(try package.checksum(in: Data("\(digest)  \(other)\n".utf8)))
            for unavailable in [[other], ["Gallery-macOS.zip"], [other, expected, expected]] {
                let result = try release(unavailable, arch)
                expectEqual(result.package == nil, true)
                expectEqual(result.url.absoluteString, page)
            }
        }
        expectEqual(try release([arm, intel], nil).package == nil, true)
        expectGreater(ReleaseVersion("1.2.0")!, ReleaseVersion("1.1.0.9")!)
    }

    func testDownloadAssetsAndChecksums() throws {
        let name = try require(GalleryUpdateArchitecture.current).archiveName
        let digest = String(repeating: "a", count: 64)
        func payload(url: String? = nil,
                     size: Int64 = 1024, digest value: String? = "sha256:" + String(repeating: "A", count: 64), checksums: Bool = false, duplicate: Bool = false) throws -> Data {
            var asset: [String: Any] = ["name": name, "size": size, "state": "uploaded", "browser_download_url": url ?? "https://github.com/owner/Renamed/releases/download/v1.0.4/" + name]
            if let value { asset["digest"] = value }
            var assets = [asset]
            if duplicate { assets.append(asset) }
            if checksums { assets.append(["name": "SHA256SUMS.txt", "size": 84, "state": "uploaded", "browser_download_url": "https://github.com/owner/Renamed/releases/download/v1.0.4/SHA256SUMS.txt"]) }
            return try JSONSerialization.data(withJSONObject: ["tag_name": "v1.0.4", "html_url": "https://github.com/owner/Renamed/releases/tag/v1.0.4", "draft": false, "prerelease": false, "assets": assets])
        }
        let valid = try require(GalleryRelease(data: payload()).package)
        expectEqual(valid.archive.sha256, digest)
        expectEqual(valid.archive.size, 1024)
        expectNotNil(try GalleryRelease(data: payload(digest: nil, checksums: true)).package)
        expectEqual(try GalleryRelease(data: payload(digest: nil)).package == nil, true)
        expectEqual(try GalleryRelease(data: payload(duplicate: true)).package == nil, true)
        for size: Int64 in [0, -1, GalleryUpdatePackage.maximumBytes + 1] {
            expectEqual(try GalleryRelease(data: payload(size: size)).package == nil, true)
        }
        for address in ["http://github.com/owner/Renamed/releases/download/v1.0.4/\(name)",
                        "https://example.com/\(name)", "https://github.com/other/Renamed/releases/download/v1.0.4/\(name)",
                        "https://github.com/owner/Renamed/releases/download/v1.0.3/\(name)",
                        "https://github.com/owner/Renamed/releases/download/v1.0.4/\(name)?other=1"] {
            expectEqual(try GalleryRelease(data: payload(url: address)).package == nil, true)
        }
        expectEqual(try valid.checksum(in: Data((digest + "  \(name)\n").utf8)), digest)
        expectEqual(try valid.checksum(in: Data((digest.uppercased() + " *\(name)\r\n").utf8)), digest)
        for invalid in [digest + " other.zip", "bad \(name)", digest + " \(name)\n" + digest + " \(name)", digest + " \(name)\nbad \(name)"] {
            expectThrows(try valid.checksum(in: Data(invalid.utf8)))
        }
    }
    func testStableReleaseAndLocalVersionComparison() throws {
        expectGreater(ReleaseVersion("1.0.2")!, ReleaseVersion("1.0.1.25")!)
        expectGreater(ReleaseVersion("v1.0.10")!, ReleaseVersion("1.0.9")!)
        expectEqual(ReleaseVersion("1.0.2"), ReleaseVersion("1.0.2.0"))
        for invalid in ["1.0", "1..2", "1.0.2-beta.1", "1.0.2+test", "1.0.2.3.4", "1.-1.2", "1.0.２", "1.0.99999999999"] {
            expectEqual(ReleaseVersion(invalid), nil)
        }
        func payload(tag: String = "v1.0.2", url: String = "https://github.com/Danningcarer/Gallery/releases/tag/v1.0.2", draft: Bool = false, prerelease: Bool = false) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["tag_name": tag, "html_url": url, "draft": draft, "prerelease": prerelease])
        }
        let release = try GalleryRelease(data: payload())
        expectEqual(release.versionName, "1.0.2")
        expectEqual(release.version, ReleaseVersion("1.0.2"))
        expectEqual(release.url.host, "github.com")
        let renamed = try GalleryRelease(data: payload(url: "https://github.com/Dannincaren/Gallery/releases/tag/v1.0.2"))
        expectEqual(renamed.version, release.version)
        expectThrows(try GalleryRelease(data: payload(draft: true)))
        expectThrows(try GalleryRelease(data: payload(prerelease: true)))
        expectThrows(try GalleryRelease(data: payload(tag: "v1.0.2-beta")))
        for url in ["https://example.com/file.zip", "http://github.com/Danningcarer/Gallery/releases/tag/v1.0.2", "https://github.com/Danningcarer/Gallery/tree/v1.0.2", "https://github.com/Danningcarer/Gallery/releases/tag/v1.0.1", "https://github.com/Danningcarer/Gallery/releases/tag/v1.0.2?next=other"] {
            expectThrows(try GalleryRelease(data: payload(url: url)))
        }
        expectThrows(try GalleryRelease(data: Data("{}".utf8)))
    }
}
