import Core
import Foundation

do {
    exit(try Core.main(Array(CommandLine.arguments.dropFirst())))
} catch {
    FileHandle.standardError.write(Data("mutaswift: \(error)\n".utf8))
    exit(3)
}
