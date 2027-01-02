import Foundation
import XCTest
import PinfindCore
import PinfindSemanticCore
@testable import PinfindContent

final class ContentAuditRegressionTests: XCTestCase {
    func testSemanticDatabasePurgePreservesFilesWhenRootSlashSelectedAndSyncsMetadata() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pinfind-semdb-audit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SemanticDatabase(url: dir.appendingPathComponent("semantic.sqlite"))
        let initial = SemanticFile(source: "startup", path: "/Users/test/doc.txt", stamp: "1:100:10", mtime: 100, size: 10)
        try db.prepare(initial)
        let vector = [Float](repeating: 0.01, count: 768)
        try db.append([SemanticPiece(ordinal: 0, page: 0, text: "hello", image: false, vector: vector)], to: initial, cursor: 1, done: true)

        // Selecting "/" must not wipe indexed entries.
        try db.purge(folders: ["/"])
        XCTAssertEqual(try db.progress(initial)?.done, true)

        // Stale mtime/size mismatch must be detected and resynced by prepare().
        let synced = SemanticFile(source: "startup", path: "/Users/test/doc.txt", stamp: "1:100:10", mtime: 200, size: 20)
        XCTAssertEqual(try db.progress(synced)?.done, false)
        try db.prepare(synced)
        XCTAssertEqual(try db.progress(synced)?.done, true)
    }

    func testOfficeExtractorHandlesBracketedMemberNames() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pinfind-office-audit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let docx = dir.appendingPathComponent("sample.docx")
        let script = """
        import zipfile, sys
        with zipfile.ZipFile(sys.argv[1], 'w') as zf:
            zf.writestr('word/document.xml', '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>Main body</w:t></w:r></w:p></w:body></w:document>')
            zf.writestr('word/header[1].xml', '<w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:p><w:r><w:t>Bracket header text</w:t></w:r></w:p></w:hdr>')
        """
        let py = Process()
        py.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        py.arguments = ["-c", script, docx.path]
        try py.run(); py.waitUntilExit()
        XCTAssertEqual(py.terminationStatus, 0)

        let extracted = try ContentExtractor().extract(docx, options: ExtractionOptions(images: false, labels: false, documents: true), cancelled: { false })
        XCTAssertTrue(extracted.text.contains("Main body"))
        XCTAssertTrue(extracted.text.contains("Bracket header text"))
    }

    func testSemanticWorkerClientSurvivesInputErrorWithoutRestartAndAvoidsSIGPIPE() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pinfind-worker-audit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pidFile = dir.appendingPathComponent("pids.txt")
        let helper = dir.appendingPathComponent("fake-worker.sh")
        let script = """
        #!/usr/bin/python3
        import base64, json, os, struct, sys
        with open(\(String(reflecting: pidFile.path)), "a") as f:
            f.write(str(os.getpid()) + "\\n")
        print(json.dumps({"ready": True, "dim": 768, "revision": \(String(reflecting: ModelFiles.revision))}), flush=True)
        for line in sys.stdin:
            req = json.loads(line)
            rid = req["id"]
            inp = req["inputs"][0]
            if inp == "reject":
                print(json.dumps({"id": rid, "ok": False, "error": "invalid input size"}), flush=True)
            elif inp == "die":
                sys.exit(0)
            else:
                vec = base64.b64encode(struct.pack("<768f", *([0.25] * 768))).decode("ascii")
                print(json.dumps({"id": rid, "ok": True, "dim": 768, "count": 1, "vectors": vec, "errors": [None]}), flush=True)
        """
        try script.write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)

        let client = SemanticWorkerClient(executable: helper, models: dir, textOnly: true)
        defer { client.close() }

        XCTAssertThrowsError(try client.embed(["reject"])) { error in
            guard case SemanticError.input = error else {
                XCTFail("Expected SemanticError.input, got \(error)"); return
            }
        }
        // Healthy worker must still be alive (only 1 PID spawned across both calls).
        let vectors = try client.embed(["hello"])
        XCTAssertEqual(vectors.count, 1)
        XCTAssertEqual(vectors[0].count, 768)
        let pids = try String(contentsOf: pidFile, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(pids.count, 1, "Per-input error must not kill a healthy worker")

        // Worker exiting unexpectedly must return a Swift error rather than killing the host via SIGPIPE.
        XCTAssertThrowsError(try client.embed(["die"]))
    }
}
