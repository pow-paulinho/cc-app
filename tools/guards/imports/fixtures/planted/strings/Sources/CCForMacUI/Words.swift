let a = "\(CCIcon.close)" // expect: CCIcon import CCTokens
let b = #"\#(CCIcon.close)"# // expect: CCIcon import CCTokens
// expect +2: CCIcon import CCTokens
let c = """
    \(CCIcon.close.rawValue)
    """
let d = "outer \("inner \(CCIcon.close)")" // expect: CCIcon import CCTokens
/* a comment */ let e = CCIcon.close // expect: CCIcon import CCTokens
let f = "CCIcon"; let g: CCIcon = .close // expect: CCIcon import CCTokens
let h = #/CCIcon/#; let i = CCIcon.close // expect: CCIcon import CCTokens
