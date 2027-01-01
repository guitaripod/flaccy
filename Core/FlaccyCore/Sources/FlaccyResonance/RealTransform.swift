import Accelerate

/// A real transform of one size, with its window and its buffers.
final class RealTransform {
    private let size: Int
    private let order: vDSP_Length
    private let setup: FFTSetup
    private let window: [Float]
    private var input: [Float]
    private var real: [Float]
    private var imaginary: [Float]
    private let scale: Float
    /// The power in each bin, a full-scale tone reading 1.
    private(set) var output: [Float]

    init?(size: Int) {
        self.size = size
        order = vDSP_Length(log2(Double(size)).rounded())
        guard let setup = vDSP_create_fftsetup(order, FFTRadix(kFFTRadix2)) else { return nil }
        self.setup = setup
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        input = [Float](repeating: 0, count: size)
        real = [Float](repeating: 0, count: size / 2)
        imaginary = real
        output = real
        let sum = window.reduce(0, +)
        scale = 1 / (sum * sum)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Works out ``output`` for the sound around the sample `centre`, with silence where there is none.
    func power(of sound: [Float], centre: Int) {
        take(sound, from: centre - size / 2)
        real.withUnsafeMutableBufferPointer { realPart in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPart in
                guard let realBase = realPart.baseAddress, let imaginaryBase = imaginaryPart.baseAddress else { return }
                var split = DSPSplitComplex(realp: realBase, imagp: imaginaryBase)
                input.withUnsafeBytes { bytes in
                    guard let pairs = bytes.bindMemory(to: DSPComplex.self).baseAddress else { return }
                    vDSP_ctoz(pairs, 2, &split, 1, vDSP_Length(size / 2))
                }
                vDSP_fft_zrip(setup, &split, 1, order, FFTDirection(FFT_FORWARD))
                split.imagp[0] = 0
                vDSP_zvmags(&split, 1, &output, 1, vDSP_Length(size / 2))
            }
        }
        var scale = scale
        vDSP_vsmul(output, 1, &scale, &output, 1, vDSP_Length(size / 2))
    }

    /// Fills the input with the windowed sound from the sample `from` on.
    private func take(_ sound: [Float], from: Int) {
        guard from >= 0, from + size <= sound.count else {
            for index in 0..<size {
                let at = from + index
                input[index] = at >= 0 && at < sound.count ? sound[at] * window[index] : 0
            }
            return
        }
        sound.withUnsafeBufferPointer {
            guard let base = $0.baseAddress else { return }
            vDSP_vmul(base + from, 1, window, 1, &input, 1, vDSP_Length(size))
        }
    }
}
