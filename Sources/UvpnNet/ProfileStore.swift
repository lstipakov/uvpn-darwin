// SPDX-License-Identifier: MPL-2.0
//
// UvpnNet: the profiles, as files the app and its tunnel share
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Foundation

/// The profiles: one config file each, NAME.conf, in a directory the app
/// and its packet tunnel both reach (the app group's container).
public struct ProfileStore: Sendable {
    /// The app group the app and its tunnel share: the flavour's, which
    /// their Info.plists name.
    public static let appGroup = Bundle.main.object(forInfoDictionaryKey: "UvpnAppGroup") as? String
        ?? "group.io.uvpn"

    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    /// The app group's profiles; without the group (an unsigned build),
    /// the process's own Application Support.
    public static var shared: ProfileStore { ProfileStore(directory: base.appendingPathComponent("profiles")) }

    /// The provider's profile (managed mode), apart from the user's.
    public static var managed: ProfileStore { ProfileStore(directory: base.appendingPathComponent("managed")) }
    /// Its one name.
    public static let managedName = "managed"

    private static var base: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? URL.applicationSupportDirectory
    }

    public enum Failure: Error, Equatable, LocalizedError {
        /// 1 to 64 of letters, digits, space, '.', '_' and '-', not
        /// starting with '.' or a space.
        case badName
        case exists
        case tooLarge

        public var errorDescription: String? {
            switch self {
            case .badName: "A profile name is 1 to 64 letters, digits, spaces, '.', '_' or '-'"
            case .exists: "A profile with that name already exists"
            case .tooLarge: "The profile is larger than 1 MiB"
            }
        }
    }

    public func names() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(".conf") }.map { String($0.dropLast(5)) }
            .filter(Self.valid).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public func url(_ name: String) -> URL { directory.appendingPathComponent(name + ".conf") }

    /// Add the profile @name with the config @text, its unsafe directives
    /// dropped (ProfileText); returns those.
    @discardableResult
    public func add(_ name: String, text: Data, replacing: Bool = false) throws -> [String] {
        guard Self.valid(name) else { throw Failure.badName }
        guard text.count <= ProfileText.maxSize else { throw Failure.tooLarge }
        if !replacing && FileManager.default.fileExists(atPath: url(name).path) { throw Failure.exists }
        let (safe, dropped) = ProfileText.dropUnsafe(text)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // a profile holds keys: the owner's only, from its creation.  No
        // complete file protection: the tunnel reconnects while locked
        let tmp = directory.appendingPathComponent(".\(name).\(UUID().uuidString).tmp")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        do {
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try file.write(contentsOf: safe)
            try file.synchronize()
            try file.close()
            guard Darwin.rename(tmp.path, url(name).path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            unlink(tmp.path)
            throw error
        }
        return dropped
    }

    public func rename(_ name: String, to new: String) throws {
        guard Self.valid(name), Self.valid(new) else { throw Failure.badName }
        guard !FileManager.default.fileExists(atPath: url(new).path) else { throw Failure.exists }
        try FileManager.default.moveItem(at: url(name), to: url(new))
    }

    /// The profile's servers, "host:port", from its remote lines.
    public func remotes(_ name: String) -> [String] {
        guard let text = try? String(contentsOf: url(name), encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let w = line.split(whereSeparator: \.isWhitespace)
            guard w.first == "remote", w.count >= 2 else { return nil }
            return w.count >= 3 ? "\(w[1]):\(w[2])" : String(w[1])
        }
    }

    public func remove(_ name: String) throws {
        guard Self.valid(name) else { throw Failure.badName }
        try FileManager.default.removeItem(at: url(name))
    }

    /// A name for a file imported as @file: its name without the extension,
    /// the characters a name may not hold as "_".
    public static func name(forImported file: URL) -> String {
        let base = file.deletingPathExtension().lastPathComponent
        // by Character: a file name may hold "ü" as "u" and a combining mark
        let ok = base.map { c -> Character in
            c.unicodeScalars.count == 1 && c.unicodeScalars.allSatisfy { allowed.contains($0) && $0.isASCII } ? c : "_"
        }
        var name = String(ok.prefix(64))
        while name.first == "." || name.first == " " { name.removeFirst() }
        return name.isEmpty ? "profile" : name
    }

    private static let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " ._-"))

    static func valid(_ name: String) -> Bool {
        (1...64).contains(name.count) && name.first != "." && name.first != " "
            && name.unicodeScalars.allSatisfy { allowed.contains($0) && $0.isASCII }
    }
}
