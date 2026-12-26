func eligible(units: Int, member: Bool) -> Bool {
    return units >= 3 && member
}

func price(units: Int, override: Int?, member: Bool) -> Int {
    guard units > 0 else { return 0 }
    let rate = override ?? 5
    let discount = member ? 2 : 1
    return units * rate - discount
}

func display(_ name: String) -> String {
    return name.uppercased()
}

func featured(_ offers: [Int]) -> Int? {
    return offers.first
}

func priority(flags: Int) -> Int {
    return flags & 3
}

func record(_ item: String, in cart: inout [String]) {
    cart.append(item)
}
