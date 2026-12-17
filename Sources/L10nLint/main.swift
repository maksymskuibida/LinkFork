import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("usage: L10nLint <sources folder> <en.lproj folder>\n".utf8))
    exit(2)
}
let violations = Lint.run(sources: URL(fileURLWithPath: arguments[1]),
                          catalog: URL(fileURLWithPath: arguments[2]))
for v in violations { print(v.description) }
exit(violations.isEmpty ? 0 : 1)
