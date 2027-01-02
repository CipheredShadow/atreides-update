import Foundation
import zlib

/// The part of the protocol buffers format that backups from Android are written in.
struct ProtoMessage {
    enum Value {
        case number(UInt64), bytes(Data)
    }

    private(set) var fields: [Int: [Value]] = [:]

    init(_ data: Data) throws {
        var reader = Reader(bytes: [UInt8](data))
        while !reader.isAtEnd {
            let key = try reader.number()
            let value: Value
            switch key & 7 {
            case 0: value = .number(try reader.number())
            case 1: value = .number(try reader.fixed(8))
            case 2: value = .bytes(try reader.bytes(Int(clamping: try reader.number())))
            case 5: value = .number(try reader.fixed(4))
            default: throw BackupProblem.damaged
            }
            fields[Int(key >> 3), default: []].append(value)
        }
    }

    private func number(_ field: Int) -> UInt64? { if case let .number(value) = fields[field]?.last { value } else { nil } }
    func long(_ field: Int) -> Int64? { number(field).map(Int64.init(bitPattern:)) }
    func int(_ field: Int) -> Int? { number(field).map { Int(Int32(truncatingIfNeeded: $0)) } }
    func bool(_ field: Int) -> Bool? { number(field).map { $0 != 0 } }
    func float(_ field: Int) -> Double? { number(field).map { Double(Float(bitPattern: UInt32(truncatingIfNeeded: $0))) } }
    func text(_ field: Int) -> String? { texts(field).last }
    func date(_ field: Int) -> Date? { long(field).flatMap { $0 > 0 ? Date(milliseconds: $0) : nil } }

    func texts(_ field: Int) -> [String] { datas(field).map { String(decoding: $0, as: UTF8.self) } }
    func messages(_ field: Int) throws -> [ProtoMessage] { try datas(field).map(ProtoMessage.init) }

    private func datas(_ field: Int) -> [Data] {
        (fields[field] ?? []).compactMap { if case let .bytes(data) = $0 { data } else { nil } }
    }

    /// A list of numbers is written either one by one or all together.
    func longs(_ field: Int) throws -> [Int64] {
        try (fields[field] ?? []).flatMap { value -> [Int64] in
            switch value {
            case let .number(number): return [Int64(bitPattern: number)]
            case let .bytes(data):
                var reader = Reader(bytes: [UInt8](data))
                var numbers: [Int64] = []
                while !reader.isAtEnd { numbers.append(Int64(bitPattern: try reader.number())) }
                return numbers
            }
        }
    }

    private struct Reader {
        let bytes: [UInt8]
        var position = 0
        var isAtEnd: Bool { position >= bytes.count }

        mutating func number() throws -> UInt64 {
            var result: UInt64 = 0
            for shift in stride(from: UInt64(0), to: 70, by: 7) {
                guard position < bytes.count else { throw BackupProblem.damaged }
                let byte = bytes[position]
                position += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte < 0x80 { return result }
            }
            throw BackupProblem.damaged
        }

        mutating func fixed(_ count: Int) throws -> UInt64 {
            try bytes(count).enumerated().reduce(0) { $0 | UInt64($1.element) << UInt64($1.offset * 8) }
        }

        mutating func bytes(_ count: Int) throws -> Data {
            guard count >= 0, count <= bytes.count - position else { throw BackupProblem.damaged }
            defer { position += count }
            return Data(bytes[position..<position + count])
        }
    }
}

struct ProtoWriter {
    private(set) var data = Data()

    private mutating func varint(_ value: UInt64) {
        var rest = value
        while rest >= 0x80 {
            data.append(UInt8(rest & 0x7F) | 0x80)
            rest >>= 7
        }
        data.append(UInt8(rest))
    }

    mutating func add(_ field: Int, _ value: Int64?) {
        guard let value else { return }
        varint(UInt64(field) << 3)
        varint(UInt64(bitPattern: value))
    }

    mutating func add(_ field: Int, _ value: Int?) { add(field, value.map(Int64.init)) }
    mutating func add(_ field: Int, _ value: Bool) { add(field, value ? 1 : 0) }
    mutating func add(_ field: Int, _ value: Date?) { add(field, value?.milliseconds) }

    mutating func add(_ field: Int, float value: Double) {
        varint(UInt64(field) << 3 | 5)
        withUnsafeBytes(of: Float(value).bitPattern.littleEndian) { data.append(contentsOf: $0) }
    }

    mutating func add(_ field: Int, _ value: Data) {
        varint(UInt64(field) << 3 | 2)
        varint(UInt64(value.count))
        data.append(value)
    }

    mutating func add(_ field: Int, _ value: String?) { if let value { add(field, Data(value.utf8)) } }

    mutating func add(_ field: Int, _ write: (inout ProtoWriter) -> Void) {
        var inner = ProtoWriter()
        write(&inner)
        add(field, inner.data)
    }
}

enum BackupProblem: LocalizedError {
    case damaged

    var errorDescription: String? { "This isn't a backup that Atreides can read, or it is damaged." }
}

enum Gzip {
    static func unpack(_ data: Data) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw BackupProblem.damaged }
        defer { inflateEnd(&stream) }
        return try run(data, &stream) { inflate(&$0, Z_NO_FLUSH) }
    }

    static func pack(_ data: Data) throws -> Data {
        var stream = z_stream()
        guard deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
        else { throw BackupProblem.damaged }
        defer { deflateEnd(&stream) }
        return try run(data, &stream) { deflate(&$0, Z_FINISH) }
    }

    private static func run(_ data: Data, _ stream: inout z_stream, _ step: (inout z_stream) -> Int32) throws -> Data {
        var input = [UInt8](data)
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        try input.withUnsafeMutableBufferPointer { source in
            stream.next_in = source.baseAddress
            stream.avail_in = UInt32(source.count)
            while true {
                let (status, left) = buffer.withUnsafeMutableBufferPointer { target -> (Int32, Int) in
                    stream.next_out = target.baseAddress
                    stream.avail_out = UInt32(target.count)
                    let status = step(&stream)
                    return (status, Int(stream.avail_out))
                }
                output.append(contentsOf: buffer[0..<buffer.count - left])
                if status == Z_STREAM_END { return }
                guard status == Z_OK, left < buffer.count else { throw BackupProblem.damaged }
            }
        }
        return output
    }
}
