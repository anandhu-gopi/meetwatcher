import Foundation

public enum ModelNames {
    public enum NemotronMultilingualStreaming {
        public static let preprocessor = "preprocessor"
        public static let encoder = "encoder"
        public static let decoder = "decoder"
        public static let joint = "joint"
        public static let tokenizer = "tokenizer.json"
        public static let metadata = "metadata.json"

        public static let preprocessorFile = preprocessor + ".mlmodelc"
        public static let encoderFile = encoder + ".mlmodelc"
        public static let decoderFile = decoder + ".mlmodelc"
        public static let jointFile = joint + ".mlmodelc"

        /// `encoder.mlmodelc` with the conv-cache slice of a concat rewritten so
        /// M2 and M3 Neural Engines compile it; the original makes Core ML run
        /// the encoder on the CPU there (issue #1141). Same weights, inputs and
        /// outputs, byte-identical results. Published once per tier in
        /// `encoder-v2/<tier>ms/` for both `latin` and `multilingual`, outside
        /// the tier folders that older releases download whole. Loaded in place
        /// of `encoder.mlmodelc` when a model directory has it.
        public static let encoderV2File = "encoder_v2.mlmodelc"
        /// Tiers with ``encoderV2File``. 4480 ms has no such slice.
        public static let encoderV2ChunkMs: Set<Int> = [560, 1120, 2240]

        static func encoderV2Subdirectory(chunkMs: Int) -> String { "encoder-v2/\(chunkMs)ms" }

        /// Same model names with the uncompiled `.mlpackage` extension that
        /// `mobius/.../coreml/build_int8/` ships before CoreML compilation.
        /// `StreamingNemotronMultilingualAsrManager` accepts either layout
        /// (compiled `.mlmodelc` is preferred when both are present).
        public static let preprocessorPackage = preprocessor + ".mlpackage"
        public static let encoderPackage = encoder + ".mlpackage"
        public static let decoderPackage = decoder + ".mlpackage"
        public static let jointPackage = joint + ".mlpackage"
    }

    public enum Nemotron3 {
        public static let silenceEmbeddingFile = "learnable_sil_emb.bin"
        public static let preEncodeProjectionFile = "pre_encode_proj_t.bin"
    }
}
