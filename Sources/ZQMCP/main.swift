import Foundation
import ZQTools
import ZQCore

do {
    try await serve(Studio())
} catch {
    FileHandle.standardError.write(Data("ZQStudio MCP: \(error.localizedDescription)\n".utf8))
    exit(1)
}
