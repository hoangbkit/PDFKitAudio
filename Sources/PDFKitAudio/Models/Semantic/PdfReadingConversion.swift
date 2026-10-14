import Foundation

public extension PdfBook {
    /// Finalizes logical reading blocks and retained omission decisions without
    /// another extraction/OCR pass. Source IDs reference `semanticDocument`.
    /// Parser-owned evidence supports joins across confirmed, omitted margins.
    /// Manual books preserve their chapter content and receive policy only.
    ///
    /// Use `.listening` parser configuration to retain inspectable margins.
    /// Cleanup-removed text cannot reappear in this result's omissions.
    func readingResult(policy: PdfReadingPolicy = .listening) throws -> PdfReadingResult {
        try PdfReadingResultFactory.make(book: self, policy: policy)
    }

    /// Same factory and result as the synchronous method, with task cancellation
    /// checked between pages, elements and mappings. Synchronous calls remain
    /// synchronous inside async functions; no ambiguous overload is introduced.
    func readingResultAsync(policy: PdfReadingPolicy = .listening) async throws -> PdfReadingResult {
        try PdfReadingResultFactory.make(book: self, policy: policy, checkpoint: { try Task.checkCancellation() })
    }
}

public extension PdfSemanticDocument {
    /// Applies reading policy to supplied content without changing its structure.
    /// Serialized/manual headers and footers carry no parser confirmation, so
    /// they remain readable unless explicitly excluded with a kind override.
    /// Persist `PdfReadingResult` itself to retain finalized omission evidence.
    func readingResult(policy: PdfReadingPolicy = .listening) throws -> PdfReadingResult {
        try PdfReadingResultFactory.make(document: self, policy: policy)
    }

    func readingResultAsync(policy: PdfReadingPolicy = .listening) async throws -> PdfReadingResult {
        try PdfReadingResultFactory.make(document: self, policy: policy, checkpoint: { try Task.checkCancellation() })
    }
}
