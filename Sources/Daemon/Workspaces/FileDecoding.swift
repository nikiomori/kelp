import Core

extension FileService {
    /// Reads a file that isn't UTF-8 as text in the encoding its bytes are in (`files.decode`).
    func decode(_ path: String) throws -> FilesDecode.Result {
        let (stamp, data) = try bytes(path)
        guard let read = TextEncoding.read(data) else { throw Unopenable.binary.error }
        return .init(text: read.text, stamp: stamp, encoding: read.encoding, isWhole: read.isWhole)
    }
}

extension FilesDecode: Handled {
    func handle(_ files: FileService) throws -> Result { try files.decode(path) }
}
