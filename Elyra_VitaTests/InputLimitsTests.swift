import Testing
@testable import Elyra_Vita

struct InputLimitsTests {
    @Test func weightAcceptsCommaAndRange() {
        #expect(InputLimits.weight(from: "72,5") == 72.5)
        #expect(InputLimits.weight(from: "72.5") == 72.5)
        #expect(InputLimits.weight(from: "5") == nil)
        #expect(InputLimits.weight(from: "725") == nil)
        #expect(InputLimits.weight(from: "abc") == nil)
    }

    @Test func waterTreatsSeparatorAsLiters() {
        #expect(InputLimits.waterAmount(from: "330") == 330)
        #expect(InputLimits.waterAmount(from: "1,5") == 1500)
        #expect(InputLimits.waterAmount(from: "0,25") == 250)
        #expect(InputLimits.waterAmount(from: "0") == nil)
        #expect(InputLimits.waterAmount(from: "6000") == nil)
        #expect(InputLimits.waterAmount(from: "") == nil)
    }
}
