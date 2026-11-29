import MacPocketCore
import Foundation
import Metal
import MetalPerformanceShaders

/// Compiled compute pipelines shared by the GPU benchmark and the GPU stress test.
final class GPUCompute: @unchecked Sendable {
    // Safe: Metal devices, queues and pipeline states are thread-safe; the class holds no mutable state.
    let device: MTLDevice
    let queue: MTLCommandQueue
    let fmaFloat: MTLComputePipelineState
    let fmaHalf: MTLComputePipelineState
    let copy: MTLComputePipelineState

    /// Each loop iteration is 16 unrolled steps of 4 independent 4-lane FMA chains:
    /// 16 × 4 × 4 × 2 = 512 floating-point operations. Unrolling keeps loop overhead out of the measurement.
    static let flopsPerIteration = 512.0
    /// x ↦ x·m + k converges to k / (1 − m) = 1 within a few thousand steps, in float and in half precision,
    /// so the output can be checked on the CPU.
    static let fmaMultiplier: Float = 0.99
    static let fmaAddend: Float = 0.01

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    template <typename T4, typename T>
    static T4 fma_chains(uint id, uint iterations) {
        T4 m = T4(T(0.99)), k = T4(T(0.01));
        T4 v0 = T4(T(id % 97) * T(0.01)), v1 = v0 + T(0.1), v2 = v0 + T(0.2), v3 = v0 + T(0.3);
        for (uint i = 0; i < iterations; i++) {
            #pragma unroll(16)
            for (int j = 0; j < 16; j++) {
                v0 = fma(v0, m, k); v1 = fma(v1, m, k); v2 = fma(v2, m, k); v3 = fma(v3, m, k);
            }
        }
        return v0 + v1 + v2 + v3;
    }

    kernel void fma_float(device float4 *out [[buffer(0)]], constant uint &iterations [[buffer(1)]],
                          uint id [[thread_position_in_grid]]) {
        out[id] = fma_chains<float4, float>(id, iterations);
    }

    kernel void fma_half(device half4 *out [[buffer(0)]], constant uint &iterations [[buffer(1)]],
                         uint id [[thread_position_in_grid]]) {
        out[id] = fma_chains<half4, half>(id, iterations);
    }

    kernel void copy_float4(device const float4 *source [[buffer(0)]], device float4 *destination [[buffer(1)]],
                            uint id [[thread_position_in_grid]]) {
        destination[id] = source[id];
    }
    """

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw BenchmarkError.gpuUnavailable
        }
        do {
            let library = try device.makeLibrary(source: Self.source, options: nil)
            func pipeline(_ name: String) throws -> MTLComputePipelineState {
                guard let function = library.makeFunction(name: name) else { throw BenchmarkError.gpu(name) }
                return try device.makeComputePipelineState(function: function)
            }
            self.device = device
            self.queue = queue
            fmaFloat = try pipeline("fma_float")
            fmaHalf = try pipeline("fma_half")
            copy = try pipeline("copy_float4")
        } catch let error as BenchmarkError {
            throw error
        } catch {
            throw BenchmarkError.gpu(error.localizedDescription)
        }
    }

    /// Encodes `encode` into one command buffer, waits for it, and returns the GPU's own execution time.
    func timed(_ encode: (MTLCommandBuffer) throws -> Void) throws -> Double {
        guard let commands = queue.makeCommandBuffer() else { throw BenchmarkError.gpu("command buffer") }
        try encode(commands)
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw BenchmarkError.gpu(error.localizedDescription) }
        let seconds = commands.gpuEndTime - commands.gpuStartTime
        guard seconds > 0 else { throw BenchmarkError.gpu("timing") }
        return seconds
    }

    /// Runs the FMA kernel over `threads` threads; returns GPU seconds.
    func runFMA(_ pipeline: MTLComputePipelineState, output: MTLBuffer, threads: Int, iterations: UInt32) throws -> Double {
        try timed { commands in
            guard let encoder = commands.makeComputeCommandEncoder() else { throw BenchmarkError.gpu("encoder") }
            var count = iterations
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(output, offset: 0, index: 0)
            encoder.setBytes(&count, length: MemoryLayout<UInt32>.size, index: 1)
            let group = min(pipeline.maxTotalThreadsPerThreadgroup, 256)
            encoder.dispatchThreads(MTLSize(width: threads, height: 1, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: group, height: 1, depth: 1))
            encoder.endEncoding()
        }
    }
}

/// GPU tests through Metal: peak FP32 and FP16 arithmetic, memory bandwidth, and a real workload —
/// single-precision matrix multiplication with Metal Performance Shaders.
public struct GPUBenchmark: Sendable {
    public var fmaThreads: Int
    /// GPU time each FMA dispatch aims for after calibration; well under the GPU watchdog.
    public var targetDispatchSeconds: Double
    public var bandwidthBytes: Int
    public var matrixSize: Int
    public var trials: Int

    public init(fmaThreads: Int = 1 << 20, targetDispatchSeconds: Double = 0.2, bandwidthBytes: Int = 256 << 20,
                matrixSize: Int = 4_096, trials: Int = 5) {
        self.fmaThreads = fmaThreads
        self.targetDispatchSeconds = targetDispatchSeconds
        self.bandwidthBytes = bandwidthBytes
        self.matrixSize = matrixSize
        self.trials = max(1, trials)
    }

    public func run(stop: BenchmarkStop, progress: BenchmarkProgressHandler) async throws -> [BenchmarkMeasurement] {
        let configuration = self
        let compute = try await BenchmarkThreads.run { try GPUCompute() }
        var results: [BenchmarkMeasurement] = []
        let steps: [(BenchmarkTestID, @Sendable () throws -> BenchmarkMeasurement)] = [
            (.gpuFP32, { try configuration.fma(compute, half: false, stop: stop) }),
            (.gpuFP16, { try configuration.fma(compute, half: true, stop: stop) }),
            (.gpuBandwidth, { try configuration.bandwidth(compute, stop: stop) }),
            (.gpuMatrix, { try configuration.matrix(compute, stop: stop) }),
        ]
        for (test, work) in steps {
            try stop.check()
            progress(.started(test))
            let measurement = try await BenchmarkThreads.run(work)
            results.append(measurement)
            progress(.finished(measurement))
        }
        return results
    }

    // MARK: Arithmetic

    func fma(_ compute: GPUCompute, half: Bool, stop: BenchmarkStop) throws -> BenchmarkMeasurement {
        let pipeline = half ? compute.fmaHalf : compute.fmaFloat
        let laneBytes = half ? 8 : 16
        guard let output = compute.device.makeBuffer(length: fmaThreads * laneBytes, options: .storageModeShared) else {
            throw BenchmarkError.gpu("buffer")
        }
        let iterations = try calibratedIterations { try compute.runFMA(pipeline, output: output, threads: fmaThreads, iterations: $0) }
        var best = Double.infinity
        for _ in 0..<trials {
            try stop.check()
            best = min(best, try compute.runFMA(pipeline, output: output, threads: fmaThreads, iterations: iterations))
        }
        try Self.validateFMA(output, half: half, threads: fmaThreads, iterations: iterations)
        let flops = Double(fmaThreads) * Double(iterations) * GPUCompute.flopsPerIteration
        return BenchmarkMeasurement(test: half ? .gpuFP16 : .gpuFP32, value: flops / best / 1e12)
    }

    /// Grows the loop count until one dispatch takes about `targetDispatchSeconds` of GPU time.
    func calibratedIterations(_ run: (UInt32) throws -> Double) throws -> UInt32 {
        var iterations: UInt32 = 64
        var seconds = try run(iterations)
        while seconds < targetDispatchSeconds / 8, iterations < 1 << 24 {
            iterations *= 4
            seconds = try run(iterations)
        }
        let scaled = Double(iterations) * targetDispatchSeconds / seconds
        return UInt32(min(max(scaled, 64), Double(1 << 24)))
    }

    /// Repeats the chains on the CPU for a few threads and compares. Each chain sits at its fixed point long
    /// before the GPU's iteration count, so a few thousand CPU steps are enough.
    static func validateFMA(_ output: MTLBuffer, half: Bool, threads: Int, iterations: UInt32) throws {
        // The half kernel's constants are rounded to half precision; use the same values on the CPU.
        let multiplier = half ? Float(Float16(GPUCompute.fmaMultiplier)) : GPUCompute.fmaMultiplier
        let addend = half ? Float(Float16(GPUCompute.fmaAddend)) : GPUCompute.fmaAddend
        let tolerance: Float = half ? 0.05 : 0.001
        let steps = min(Int(iterations) * 16, 20_000)
        for id in [0, 1, threads / 2, threads - 1] {
            var expected: Float = 0
            let start = Float(id % 97) * 0.01
            for chain in 0..<4 {
                var value = start + Float(chain) * 0.1
                for _ in 0..<steps { value = value * multiplier + addend }
                expected += value
            }
            let actual: Float
            if half {
                actual = Float(output.contents().assumingMemoryBound(to: Float16.self)[id * 4])
            } else {
                actual = output.contents().assumingMemoryBound(to: Float.self)[id * 4]
            }
            guard abs(actual - expected) <= abs(expected) * tolerance else {
                throw BenchmarkError.validationFailed(half ? "FP16" : "FP32")
            }
        }
    }

    // MARK: Bandwidth

    func bandwidth(_ compute: GPUCompute, stop: BenchmarkStop) throws -> BenchmarkMeasurement {
        let device = compute.device
        guard let source = device.makeBuffer(length: bandwidthBytes, options: .storageModeShared),
              let destination = device.makeBuffer(length: bandwidthBytes, options: .storageModeShared) else {
            throw BenchmarkError.gpu("buffer")
        }
        let floats = source.contents().assumingMemoryBound(to: Float.self)
        for index in 0..<(bandwidthBytes / 4) { floats[index] = Float(index & 0xFFFF) }
        let elements = bandwidthBytes / 16
        var best = Double.infinity
        for _ in 0..<(trials + 1) {
            try stop.check()
            let seconds = try compute.timed { commands in
                guard let encoder = commands.makeComputeCommandEncoder() else { throw BenchmarkError.gpu("encoder") }
                encoder.setComputePipelineState(compute.copy)
                encoder.setBuffer(source, offset: 0, index: 0)
                encoder.setBuffer(destination, offset: 0, index: 1)
                encoder.dispatchThreads(MTLSize(width: elements, height: 1, depth: 1),
                                        threadsPerThreadgroup: MTLSize(width: min(compute.copy.maxTotalThreadsPerThreadgroup, 256), height: 1, depth: 1))
                encoder.endEncoding()
            }
            best = min(best, seconds)
        }
        let copied = destination.contents().assumingMemoryBound(to: Float.self)
        for index in stride(from: 0, to: bandwidthBytes / 4, by: 4_099) where copied[index] != floats[index] {
            throw BenchmarkError.validationFailed("GPU copy")
        }
        // Read plus write, as STREAM counts Copy.
        return BenchmarkMeasurement(test: .gpuBandwidth, value: Double(2 * bandwidthBytes) / best / 1e9)
    }

    // MARK: Matrix multiplication

    func matrix(_ compute: GPUCompute, stop: BenchmarkStop) throws -> BenchmarkMeasurement {
        let device = compute.device, size = matrixSize
        guard MPSSupportsMTLDevice(device) else { throw BenchmarkError.gpu("MPS") }
        let rowBytes = MPSMatrixDescriptor.rowBytes(forColumns: size, dataType: .float32)
        let descriptor = MPSMatrixDescriptor(rows: size, columns: size, rowBytes: rowBytes, dataType: .float32)
        guard let bufferA = device.makeBuffer(length: rowBytes * size, options: .storageModeShared),
              let bufferB = device.makeBuffer(length: rowBytes * size, options: .storageModeShared),
              let bufferC = device.makeBuffer(length: rowBytes * size, options: .storageModeShared) else {
            throw BenchmarkError.gpu("buffer")
        }
        let stride = rowBytes / 4
        let a = bufferA.contents().assumingMemoryBound(to: Float.self)
        let b = bufferB.contents().assumingMemoryBound(to: Float.self)
        for row in 0..<size {
            for column in 0..<size {
                a[row * stride + column] = Float((row * 7 + column * 3) % 17) / 17 - 0.5
                b[row * stride + column] = Float((row * 5 + column * 11) % 13) / 13 - 0.5
            }
        }
        let matrixA = MPSMatrix(buffer: bufferA, descriptor: descriptor)
        let matrixB = MPSMatrix(buffer: bufferB, descriptor: descriptor)
        let matrixC = MPSMatrix(buffer: bufferC, descriptor: descriptor)
        let multiply = MPSMatrixMultiplication(device: device, transposeLeft: false, transposeRight: false,
                                               resultRows: size, resultColumns: size, interiorColumns: size,
                                               alpha: 1, beta: 0)
        var best = Double.infinity
        for _ in 0..<(trials + 1) {
            try stop.check()
            best = min(best, try compute.timed { multiply.encode(commandBuffer: $0, leftMatrix: matrixA, rightMatrix: matrixB, resultMatrix: matrixC) })
        }
        let c = bufferC.contents().assumingMemoryBound(to: Float.self)
        for (row, column) in [(0, 0), (size / 3, size / 2), (size - 1, size - 1)] {
            var expected: Float = 0
            for k in 0..<size { expected += a[row * stride + k] * b[k * stride + column] }
            guard abs(c[row * stride + column] - expected) <= max(0.01, abs(expected) * 0.001) else {
                throw BenchmarkError.validationFailed("SGEMM")
            }
        }
        let flops = 2 * pow(Double(size), 3)
        return BenchmarkMeasurement(test: .gpuMatrix, value: flops / best / 1e12)
    }
}
