declare module "word-extractor" {
  interface WordDocument {
    getBody(): string;
  }

  class WordExtractor {
    extract(input: Buffer): Promise<WordDocument>;
  }

  export default WordExtractor;
}

declare module "yauzl" {
  interface ArchiveEntry {
    fileName: string;
    uncompressedSize: number;
    generalPurposeBitFlag: number;
  }

  interface Archive {
    entryCount: number;
    close(): void;
    readEntry(): void;
    on(event: "entry", listener: (entry: ArchiveEntry) => void): Archive;
    on(event: "end", listener: () => void): Archive;
    on(event: "error", listener: (error: Error) => void): Archive;
  }

  export function fromBuffer(
    buffer: Buffer,
    options: { lazyEntries: boolean; validateEntrySizes: boolean },
    callback: (error: Error | null, archive: Archive) => void,
  ): void;
}

declare module "@paddleocr/paddleocr-js" {
  export const PaddleOCR: {
    create(options?: any): Promise<{
      predict(canvas: HTMLCanvasElement): Promise<Array<{ items: Array<{ text: string }> }>>;
      dispose(): Promise<void>;
    }>;
  };
}
