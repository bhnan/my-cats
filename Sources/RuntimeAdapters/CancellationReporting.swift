import Foundation

/// Preserve best-effort cleanup behavior while making failures observable.
public enum CancellationReporting {
  public static func attempt(
    actor: String, action: String, log: (String) -> Void, operation: () throws -> Void
  ) {
    do {
      try operation()
    } catch {
      log("cleanup failed actor=\(actor) action=\(action) error=\(error)")
    }
  }
}
