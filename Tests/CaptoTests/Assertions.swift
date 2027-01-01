import Testing
import Foundation
func expectEqual<T: Equatable>(_ lhs: T,_ rhs: T,sourceLocation: SourceLocation = #_sourceLocation) { #expect(lhs == rhs,sourceLocation:sourceLocation) }
func expectEqual(_ lhs: Double,_ rhs: Double,accuracy: Double,sourceLocation: SourceLocation = #_sourceLocation) { #expect(abs(lhs-rhs)<=accuracy,sourceLocation:sourceLocation) }
func expectTrue(_ value: Bool,sourceLocation: SourceLocation = #_sourceLocation) { #expect(value,sourceLocation:sourceLocation) }
func expectFalse(_ value: Bool,sourceLocation: SourceLocation = #_sourceLocation) { #expect(!value,sourceLocation:sourceLocation) }
func expectNil<T>(_ value: T?,sourceLocation: SourceLocation = #_sourceLocation) { #expect(value == nil,sourceLocation:sourceLocation) }
func expectGreater<T: Comparable>(_ lhs: T,_ rhs: T,sourceLocation: SourceLocation = #_sourceLocation) { #expect(lhs>rhs,sourceLocation:sourceLocation) }
func expectLess<T: Comparable>(_ lhs: T,_ rhs: T,sourceLocation: SourceLocation = #_sourceLocation) { #expect(lhs<rhs,sourceLocation:sourceLocation) }
func expectThrows<T>(_ expression: @autoclosure () throws -> T,sourceLocation: SourceLocation = #_sourceLocation) { do { _=try expression(); Issue.record("Expected an error",sourceLocation:sourceLocation) } catch {} }
