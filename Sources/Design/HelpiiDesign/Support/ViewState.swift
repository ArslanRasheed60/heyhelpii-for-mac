import SwiftUI

/// The public SwiftUI `State` property wrapper under a name the Command Line Tools SDK cannot confuse with its
/// same-named `State` macro, whose plugin only ships with Xcode. UI packages should use this instead of `@State`.
public typealias ViewState<Value> = SwiftUI.State<Value>
