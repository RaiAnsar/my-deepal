import Testing
import Foundation
@testable import DeepalKit

@Suite struct ServicePlanTests {
    @Test func ownerSchedule() throws {
        let plan = try #require(ServicePlan(due: 4800, interval: 9000, lead: 250))
        #expect(plan.remaining(at: nil) == nil)
        #expect(plan.remaining(at: .nan) == nil)
        #expect(plan.remaining(at: 4810) == -10)
        #expect(plan.remaining(at: 4800) == 0)
        let updated = try #require(plan.serviced(at: 4700))
        #expect(updated.due == 13700)
        #expect(updated.remaining(at: 4600) == nil)
        #expect(updated.serviced(at: 4600) == nil)
        #expect(ServicePlan(due: 1, interval: 100, lead: 100) == nil)
        let corrupt = Data(#"{"due":-1,"interval":500,"lead":0}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ServicePlan.self, from: corrupt) }
        #expect(try JSONDecoder().decode(ServicePlan.self, from: JSONEncoder().encode(updated)) == updated)
    }
}
