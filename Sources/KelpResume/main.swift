import Foundation

// `kelp-resume FILE`: what Run Again types (SessionRestart.typed). FILE holds the folder (the first line, maybe empty),
// then the program and its arguments, one to a line. It goes, then the program runs in that folder in place of this
// one (exec): the shell's own child, as the program was, and none of its arguments ever read as shell text.

func fail(_ code: Int32, _ why: String) -> Never {
    FileHandle.standardError.write(Data("kelp-resume: \(why)\n".utf8))
    exit(code)
}

let args = CommandLine.arguments
guard args.count == 2 else { fail(64, "usage: kelp-resume FILE (a file Kelp's Run Again wrote)") }
var lines: [String]
do {
    lines = try String(contentsOfFile: args[1], encoding: .utf8).components(separatedBy: "\n")
} catch {
    fail(66, "\(args[1]): \(error.localizedDescription)")
}
unlink(args[1])
if lines.last == "" { lines.removeLast() }   // the file's last newline
guard lines.count > 1 else { fail(65, "nothing to run in \(args[1])") }
let dir = lines.removeFirst()
if !dir.isEmpty {
    guard chdir(dir) == 0 else { fail(1, "\(dir): \(String(cString: strerror(errno)))") }
    setenv("PWD", dir, 1)
}
let argv = lines.map { strdup($0) } + [nil]
execvp(lines[0], argv)
fail(127, "\(lines[0]): \(String(cString: strerror(errno)))")
