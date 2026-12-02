/// The quick bar uses the same state to label and choose a toy action.
public enum ToyQuickToggle {
  public enum BallAction: Equatable { case roll, putAway }
  public static func ballAction(isOut: Bool) -> BallAction { isOut ? .putAway : .roll }
  public static func isDismiss(_ symbol: String, ballOut: Bool, wandOut: Bool) -> Bool {
    (symbol == "🧶" && ballOut) || (symbol == "🪶" && wandOut)
  }
  public static func label(_ symbol: String, ballOut: Bool, wandOut: Bool) -> String {
    if symbol == "🧶" && ballOut { return "收起" }
    if symbol == "🪶" && wandOut { return "放下" }
    return symbol
  }
}
