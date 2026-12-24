import Foundation

/// A folder where an app registered its helper for browser extensions: `com.vault` for one of Chrome's store, `com.fox`
/// for a Firefox add-on. The helper answers each message with who called it and what it heard, and ends at "bye"; a
/// stubborn one stays after there's nothing more to read.
public func nativeHosts(stubborn: Bool = false) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let helper = folder.appendingPathComponent("helper")
    let script = #"""
        #!/usr/bin/perl
        $| = 1; binmode STDIN; binmode STDOUT;
        while (read(STDIN, my $head, 4) == 4) {
            read(STDIN, my $body, unpack('V', $head));
            last if $body eq '"bye"';
            my $out = "{\"from\":\"$ARGV[-1]\",\"heard\":$body}";
            print pack('V', length $out), $out;
        }
        """# + (stubborn ? "\nsleep 60;\n" : "\n")
    try Data(script.utf8).write(to: helper)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
    for (file, name, allowed) in [
        ("com.vault", "com.vault", #""allowed_origins": ["chrome-extension://ponmlkjihgfedcbaponmlkjihgfedcbb/"]"#),
        ("com.fox", "com.fox", #""allowed_extensions": ["fox@vault.example"]"#),
        ("com.other", "com.vault", #""allowed_origins": ["chrome-extension://ponmlkjihgfedcbaponmlkjihgfedcbb/"]"#)
    ] {
        try Data(#"{"name": "\#(name)", "path": "\#(helper.path)", "type": "stdio", \#(allowed)}"#.utf8)
            .write(to: folder.appendingPathComponent(file + ".json"))
    }
    return folder
}
