import Testing

@testable import RuntimeAdapters

private enum FakeStopError: Error { case failed }

@Test func cancellationReportingIncludesActorActionAndFailure() {
  var messages: [String] = []
  CancellationReporting.attempt(
    actor: "xiashu", action: "cancel/stop clip=walk", log: { messages.append($0) }
  ) {
    throw FakeStopError.failed
  }
  #expect(messages.count == 1)
  #expect(messages[0].contains("actor=xiashu"))
  #expect(messages[0].contains("action=cancel/stop clip=walk"))
  #expect(messages[0].contains("failed"))
}

@Test func successfulCleanupIsNotReportedAsFailure() {
  var messages: [String] = []
  CancellationReporting.attempt(actor: "xiashu", action: "hide/stop", log: { messages.append($0) })
  {}
  #expect(messages.isEmpty)
}
