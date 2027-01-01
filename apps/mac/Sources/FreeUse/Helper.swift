import Foundation

struct Policy: Decodable, Equatable {
    var revision: String
    var appsOn, tabsOn: Bool
    /// Milliseconds since 1970; 0 is not paused, -1 is until somebody resumes.
    var pausedUntil: Int64
    var appsPaused, tabsPaused: Bool
    var allow: [String]
    var cursor, agentDisplay: Bool
}

struct Server: Decodable, Equatable {
    enum State: String, Decodable { case running, stopped, local, noAddress = "no-address" }
    var state: State
    var version: String?
    var connected, working: Int?
}

struct Status: Decodable, Equatable {
    var policy: Policy
    var server: Server
    var browser: String
    var blocked: [String]
    var service, log, engine: String?
}

/// Using apps while the Mac is locked. Not there: this build of FreeUse can't.
struct LockedUse: Decodable, Equatable {
    var on, works, outdated: Bool
    /// What FreeUse Guardian still needs from macOS.
    var missing: [String]
}

struct Checks: Decodable, Equatable { var accessibility, screenshots, browser: Bool?; var lockedUse: LockedUse? }
struct Saved: Decodable { var policy: Policy }
struct Done: Decodable {}

enum HelperError: Error, Equatable {
    /// `freeuse app` has not linked this app to a configuration.
    case notSetUp
    case gone
    /// The helper's own words for a person.
    case refused(String)
}

protocol Helping: AnyObject {
    func ask<T: Decodable>(_ name: String, _ details: [String: Any]) async throws -> T
}

extension Helping {
    func ask<T: Decodable>(_ name: String) async throws -> T { try await ask(name, [:]) }
}

private struct Reply<T: Decodable>: Decodable { let ok: T?; let error: String? }

/// FreeUse's own Node program next to the server. It reads and writes the settings that the server follows.
final class Helper: Helping {
    struct Link: Decodable { let node, cli, config: String }

    static var link: Link? {
        let file = URL.applicationSupportDirectory.appending(path: "FreeUse/app.json")
        return try? JSONDecoder().decode(Link.self, from: Data(contentsOf: file))
    }

    private var process: Process?
    private var input: FileHandle?
    private var waiting: [Int: CheckedContinuation<Data, Error>] = [:]
    private var last = 0

    func ask<T: Decodable>(_ name: String, _ details: [String: Any]) async throws -> T {
        if process?.isRunning != true { try start() }
        last += 1
        let id = last
        var line = try JSONSerialization.data(withJSONObject: details.merging(["id": id, "do": name]) { $1 })
        line.append(0x0a)
        let answer = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            waiting[id] = continuation
            do { try input?.write(contentsOf: line) } catch { waiting.removeValue(forKey: id)?.resume(throwing: HelperError.gone) }
        }
        let reply = try JSONDecoder().decode(Reply<T>.self, from: answer)
        guard let ok = reply.ok else { throw HelperError.refused(reply.error ?? "FreeUse could not do that.") }
        return ok
    }

    private func start() throws {
        guard let link = Self.link else { throw HelperError.notSetUp }
        let child = Process(), stdin = Pipe(), stdout = Pipe()
        child.executableURL = URL(fileURLWithPath: link.node)
        child.arguments = [link.cli, "app-helper", "--config", link.config]
        child.standardInput = stdin
        child.standardOutput = stdout
        child.standardError = FileHandle.nullDevice
        do { try child.run() } catch { throw HelperError.gone }
        process = child
        input = stdin.fileHandleForWriting
        Task { [weak self] in
            struct Head: Decodable { let id: Int? }
            do {
                for try await line in stdout.fileHandleForReading.bytes.lines {
                    let data = Data(line.utf8)
                    guard let id = try? JSONDecoder().decode(Head.self, from: data).id else { continue }
                    self?.waiting.removeValue(forKey: id)?.resume(returning: data)
                }
            } catch {}
            self?.ended(child)
        }
    }

    private func ended(_ child: Process) {
        guard child === process else { return }
        process = nil
        input = nil
        let open = waiting.values
        waiting = [:]
        for continuation in open { continuation.resume(throwing: HelperError.gone) }
    }
}
