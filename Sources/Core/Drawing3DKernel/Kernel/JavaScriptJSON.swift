import Foundation
import JavaScriptCore

/// The context is made on first use and kept behind a lock.
enum JavaScriptJSON {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var context: JSContext?

    /// `.failure(message)` with the thrown message, or `.success(json)` with the value written back out by `JSON.stringify`.
    static func parse(_ text: String) -> Result<String, Failure> {
        lock.lock(); defer { lock.unlock() }
        let context = Self.context ?? JSContext()!
        Self.context = context
        context.setObject(text, forKeyedSubscript: "__recipeText" as NSString)
        let result = context.evaluateScript("""
            (function () { try { return { ok: JSON.stringify(JSON.parse(__recipeText)) }; }
              catch (e) { return { error: String(e && e.message || e) }; } })()
            """)
        context.setObject(nil, forKeyedSubscript: "__recipeText" as NSString)
        if let error = result?.objectForKeyedSubscript("error"), error.isString { return .failure(Failure(message: error.toString())) }
        let ok = result?.objectForKeyedSubscript("ok")
        return .success(ok?.isString == true ? ok!.toString() : "null")
    }

    struct Failure: Error, Equatable { let message: String }
}
