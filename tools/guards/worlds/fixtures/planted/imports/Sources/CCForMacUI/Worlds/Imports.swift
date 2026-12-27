import Foundation
import SwiftUI
import CCStudioModel
import CCBoardView
import CCDesign
import CCTokens
import struct SwiftUI.Color
@preconcurrency import Foundation
internal import CCBoardView

import Network // expect: imports Network
import AppKit // expect: imports AppKit
public import Security // expect: imports Security
import struct CCCoreLink.CoreLink // expect: imports CCCoreLink
import func Darwin.fork // expect: imports Darwin
import Foundation.NSFileManager // a module may import: what it names, the code names
import os.log // expect: imports os
@preconcurrency import Combine // expect: imports Combine
@testable import CCStudioModel // expect: imports CCStudioModel with @testable
@testable
import CCBoardView // expect: imports CCBoardView with @testable
@_spi(Testing) import CCDesign // expect: imports CCDesign with @_spi
@_exported import SwiftUI // expect: imports SwiftUI with @_exported
@_exported import CCPairing // expect: imports CCPairing | imports CCPairing with @_exported
#if canImport(LocalAuthentication)
import LocalAuthentication // expect: imports LocalAuthentication
#endif
import `WebKit` // expect: imports WebKit

// import UserNotifications: in a comment, no import.
let words = "import ServiceManagement" // in a string, no import either
