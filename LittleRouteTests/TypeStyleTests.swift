import Testing
@testable import LittleRoute

struct TypeStyleTests {
    @Test func boldTextRaisesEveryWeight() {
        for contrast in [false, true] {
            #expect(TypeStyle.Weight.light.adapted(boldText: true, increasedContrast: contrast) == .regular)
            #expect(TypeStyle.Weight.regular.adapted(boldText: true, increasedContrast: contrast) == .bold)
            #expect(TypeStyle.Weight.bold.adapted(boldText: true, increasedContrast: contrast) == .bold)
        }
    }

    @Test func increasedContrastRaisesOnlyLightText() {
        #expect(TypeStyle.Weight.light.adapted(boldText: false, increasedContrast: true) == .regular)
        #expect(TypeStyle.Weight.regular.adapted(boldText: false, increasedContrast: true) == .regular)
        #expect(TypeStyle.Weight.light.adapted(boldText: false, increasedContrast: false) == .light)
    }
}
