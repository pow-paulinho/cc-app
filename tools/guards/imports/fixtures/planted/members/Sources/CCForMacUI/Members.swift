struct Holder {
    let CCIcon = 1
}

let member = Holder().CCIcon
let staticMember = CCIcon.close // expect: CCIcon import CCTokens
let all = CCIcon.allCases // expect: CCIcon import CCTokens
let array = [CCIcon]() // expect: CCIcon import CCTokens
let metatype = CCIcon.self // expect: CCIcon import CCTokens
let qualified = CCTokens.CCIcon.close // expect: CCIcon import CCTokens
let chained = CCIcon.close.rawValue.count // expect: CCIcon import CCTokens
