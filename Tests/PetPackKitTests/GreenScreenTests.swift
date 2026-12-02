import Testing

@testable import PetPackKit

@Test func greenBackgroundIsTransparent() {
  #expect(ChromaKey.alpha(blue: 40, green: 180, red: 30) == 0)
}
@Test func neutralSubjectIsOpaque() {
  #expect(ChromaKey.alpha(blue: 190, green: 200, red: 200) == 255)
}
@Test func yellowGreenEyesStayOpaque() {
  #expect(ChromaKey.alpha(blue: 0, green: 255, red: 212) == 255)
}
@Test func saturationTransitionIsSoft() {
  let a = ChromaKey.alpha(blue: 166, green: 240, red: 166)
  #expect(a > 0 && a < 255)
}
@Test func darkGreenShadowIsTransparent() {
  #expect(ChromaKey.alpha(blue: 12, green: 60, red: 10) == 0)
}
