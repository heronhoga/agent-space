import Foundation

public enum GitBranchResolver {
    private struct CacheEntry {
        let headPath: String?
        let headMtime: Date?
        let branch: String?
        let checkedAt: Date
    }

    private static let lock = NSLock()
    private static var cache: [String: CacheEntry] = [:]

    /// Resolves the current git branch (or short detached HEAD SHA) for a workspace directory,
    /// supporting both standard `.git` directories and git worktree `.git` pointer files with zero subprocesses.
    public static func branch(forWorkspace workspacePath: String?) -> String? {
        guard let rawPath = workspacePath, !rawPath.isEmpty else { return nil }
        let key = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        let now = Date()

        lock.lock()
        if let entry = cache[key] {
            // Fast path: if checked within 3 seconds, return immediately.
            if now.timeIntervalSince(entry.checkedAt) < 3.0 {
                lock.unlock()
                return entry.branch
            }
            // If we know the HEAD path and its mtime hasn't changed, reuse cached branch.
            if let headPath = entry.headPath,
               let attrs = try? FileManager.default.attributesOfItem(atPath: headPath),
               let mtime = attrs[.modificationDate] as? Date,
               mtime == entry.headMtime {
                cache[key] = CacheEntry(headPath: headPath, headMtime: mtime, branch: entry.branch, checkedAt: now)
                lock.unlock()
                return entry.branch
            }
        }
        lock.unlock()

        let resolved = resolveUncached(workspacePath: key)

        lock.lock()
        if cache.count > 128 {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = CacheEntry(
            headPath: resolved.headPath,
            headMtime: resolved.headMtime,
            branch: resolved.branch,
            checkedAt: now
        )
        lock.unlock()

        return resolved.branch
    }

    private static func resolveUncached(workspacePath: String) -> (headPath: String?, headMtime: Date?, branch: String?) {
        guard let headURL = findGitHeadURL(startingAt: URL(fileURLWithPath: workspacePath)) else {
            return (nil, nil, nil)
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: headURL.path)
        let mtime = attrs?[.modificationDate] as? Date

        guard let headText = try? String(contentsOf: headURL, encoding: .utf8) else {
            return (headURL.path, mtime, nil)
        }

        let trimmed = headText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("ref:") {
            let refPart = trimmed.dropFirst(4).trimmingCharacters(in: .whitespacesAndNewlines)
            if refPart.hasPrefix("refs/heads/") {
                let branch = String(refPart.dropFirst("refs/heads/".count))
                return (headURL.path, mtime, branch.isEmpty ? nil : branch)
            }
            if !refPart.isEmpty {
                return (headURL.path, mtime, refPart)
            }
            return (headURL.path, mtime, nil)
        }

        // Detached HEAD commit hash -> return 7-character short SHA.
        let isHex = trimmed.count >= 7 && trimmed.allSatisfy { $0.isHexDigit }
        if isHex {
            return (headURL.path, mtime, String(trimmed.prefix(7)))
        }
        return (headURL.path, mtime, nil)
    }

    private static func findGitHeadURL(startingAt directory: URL) -> URL? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        var cursor = directory
        if fm.fileExists(atPath: cursor.path, isDirectory: &isDir), !isDir.boolValue {
            cursor = cursor.deletingLastPathComponent()
        }

        for _ in 0..<6 {
            let dotGit = cursor.appendingPathComponent(".git", isDirectory: false)
            var dotGitIsDir: ObjCBool = false
            if fm.fileExists(atPath: dotGit.path, isDirectory: &dotGitIsDir) {
                if dotGitIsDir.boolValue {
                    let head = dotGit.appendingPathComponent("HEAD", isDirectory: false)
                    return fm.fileExists(atPath: head.path) ? head : nil
                } else if let pointer = try? String(contentsOf: dotGit, encoding: .utf8) {
                    // Worktree or submodule: `.git` is a file containing `gitdir: <path>`.
                    for rawLine in pointer.split(separator: "\n") {
                        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        if line.lowercased().hasPrefix("gitdir:") {
                            let target = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !target.isEmpty else { return nil }
                            let gitDirURL: URL = target.hasPrefix("/")
                                ? URL(fileURLWithPath: target, isDirectory: true)
                                : cursor.appendingPathComponent(target, isDirectory: true).standardizedFileURL
                            let head = gitDirURL.appendingPathComponent("HEAD", isDirectory: false)
                            return fm.fileExists(atPath: head.path) ? head : nil
                        }
                    }
                }
            }

            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path || parent.path == "/Users" || parent.path == "/" {
                break
            }
            cursor = parent
        }
        return nil
    }
}
