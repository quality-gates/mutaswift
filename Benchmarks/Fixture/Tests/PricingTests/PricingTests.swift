import XCTest
@testable import Pricing

final class PricingTests: XCTestCase {
    func testMembershipBoundary() {
        XCTAssertTrue(eligible(units: 3, member: true))
        XCTAssertFalse(eligible(units: 3, member: false))
        XCTAssertFalse(eligible(units: 2, member: true))
    }

    func testQuotes() {
        XCTAssertEqual(price(units: 0, override: 8, member: true), 0)
        XCTAssertEqual(price(units: 3, override: 8, member: true), 22)
        XCTAssertEqual(price(units: 2, override: nil, member: false), 9)
    }

    func testOffer() {
        XCTAssertEqual(display("Tea"), "TEA")
        XCTAssertEqual(featured([7, 3]), 7)
        XCTAssertEqual(priority(flags: 6), 2)
    }

    func testCart() {
        var cart = ["Milk"]
        Pricing.record("Tea", in: &cart)
        XCTAssertEqual(cart, ["Milk", "Tea"])
    }
}
