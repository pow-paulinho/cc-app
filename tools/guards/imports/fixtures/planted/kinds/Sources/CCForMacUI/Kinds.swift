import SwiftUI

// Each kind of type, named without its module's import.
let point = CCPoint() // expect: CCPoint import CCTokens
let shape: CCShape? = nil // expect: CCShape import CCTokens
final class Ring: CCCircle {} // expect: CCCircle import CCTokens
let icon = CCIcon.close // expect: CCIcon import CCTokens
let path: [CCPath] = [] // expect: CCPath import CCTokens
struct Themed: CCThemed {} // expect: CCThemed import CCTokens
let registry: CCRegistry? = nil // expect: CCRegistry import CCTokens
let points: CCPoints = [] // expect: CCPoints import CCTokens
let tool = CCTool() // expect: CCTool import CCTokens
let screen: CCScreen.Type? = nil // expect: CCScreen import CCTokens
let later = CCLater.self // expect: CCLater import CCTokens
let display: RSVirtualDisplay? = nil // expect: RSVirtualDisplay import VirtualDisplay
let scale: RSDisplayScale = .one // expect: RSDisplayScale import VirtualDisplay
