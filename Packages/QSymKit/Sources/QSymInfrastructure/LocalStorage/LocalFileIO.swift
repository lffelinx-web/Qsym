import Foundation
import QSymIdentity
import QSymMessaging

/// Operaciones de archivo del almacenamiento local. Inyectables para probar escrituras
/// interrumpidas, falta de espacio y archivos dañados.
public protocol LocalFileIO: Sendable {
    func read(_ url: URL) throws -> Data
    /// Escritura **atómica**: archivo temporal y `rename`. Si se interrumpe, el archivo anterior queda intacto.
    func writeAtomically(_ data: Data, to url: URL) throws
    func contents(of directory: URL) throws -> [URL]
    func move(_ source: URL, to destination: URL) throws
    func remove(_ url: URL) throws
    func fileExists(_ url: URL) -> Bool
    func ensureDirectory(_ url: URL) throws
}

/// Sistema de archivos real.
/// - Protección `completeUntilFirstUserAuthentication` (§15 P5).
/// - El temporal es `<archivo>.tmp` en la misma carpeta; `rename` es atómico en el mismo volumen.
public struct SystemFileIO: LocalFileIO {
    public init() {}

    public func read(_ url: URL) throws -> Data { try Data(contentsOf: url) }

    public func writeAtomically(_ data: Data, to url: URL) throws {
        let temporary = url.appendingPathExtension("tmp")
        try data.write(to: temporary, options: [.completeFileProtectionUntilFirstUserAuthentication])
        guard rename(temporary.path, url.path) == 0 else {
            let code = errno
            try? FileManager.default.removeItem(at: temporary)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    public func contents(of directory: URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    }

    public func move(_ source: URL, to destination: URL) throws {
        try FileManager.default.moveItem(at: source, to: destination)
    }

    public func remove(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    public func fileExists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    public func ensureDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication,
        ])
    }
}

/// Carpetas del almacenamiento local de la mensajería: `Application Support/QSym/<QSymID>/`
/// (§6.5 y §15 P5). Cada identidad solo abre la suya.
public enum LocalMessagingStorage {
    /// Carpeta de una identidad. `root` permite usar una carpeta temporal en las pruebas.
    public static func directory(for me: QSymID, root: URL? = nil, io: any LocalFileIO = SystemFileIO()) throws -> URL {
        let base: URL
        if let root {
            base = root
        } else {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            base = support.appendingPathComponent("QSym", isDirectory: true)
        }
        try io.ensureDirectory(base)
        excludeFromBackup(base)
        let identity = base.appendingPathComponent(me.rawValue, isDirectory: true)
        try io.ensureDirectory(identity)
        return identity
    }

    /// Excluida de la copia de seguridad (§15 P5).
    static func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try? mutable.setResourceValues(values)
    }

    /// Clasificación de errores de escritura.
    static func classify(_ error: any Error) -> LocalStoreError {
        if let store = error as? LocalStoreError { return store }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileWriteOutOfSpaceError { return .insufficientStorage }
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOSPC) || ns.code == Int(EDQUOT) { return .insufficientStorage }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain, underlying.code == Int(ENOSPC) {
            return .insufficientStorage
        }
        return .writeFailed
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    /// Mueve un archivo ilegible a `quarantine/` con marca de tiempo. Nunca lo borra.
    static func quarantine(_ file: URL, in identityDirectory: URL, io: any LocalFileIO) -> String {
        let folder = identityDirectory.appendingPathComponent("quarantine", isDirectory: true)
        let name = "\(Int(Date().timeIntervalSince1970 * 1000))-\(file.deletingLastPathComponent().lastPathComponent)-\(file.lastPathComponent)"
        let destination = folder.appendingPathComponent(name)
        do {
            try io.ensureDirectory(folder)
            try io.move(file, to: destination)
        } catch {
            // Si ni siquiera se puede mover, se deja donde está (tampoco se borra).
            return file.lastPathComponent
        }
        return name
    }
}
