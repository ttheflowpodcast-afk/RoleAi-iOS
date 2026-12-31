import Accelerate
import Foundation

/// Whisper's periodic Hann, centered reflection and 128-bin Slaney filterbank.
struct Spectrum {
    private let transform: [Float]
    private let bank: [Float]
    init(root: URL) throws {
        let bytes = try Data(contentsOf:root.appendingPathComponent("Filter.bin"))
        guard bytes.count == 128*201*4 else { throw Problem("Mel filters") }
        bank = bytes.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
        var kernel = [Float](repeating:0,count:400*402)
        for k in 0...200 {
            for n in 0..<400 {
                let phase = 2 * Double.pi * Double(n) / 400
                let hann = 0.5 - 0.5 * cos(phase)
                kernel[n*402+k] = Float(hann*cos(phase*Double(k)))
                kernel[n*402+201+k] = Float(-hann*sin(phase*Double(k)))
            }
        }
        transform = kernel
    }

    func logMel(_ speech: [Float]) throws -> [Float] {
        guard !speech.isEmpty, speech.count <= 480000 else { throw Problem("Invalid audio window") }
        let frames = min(3000, (speech.count+359)/160)
        var result = [Float](repeating:-10,count:128*3000)
        var samples = [Float](repeating:0,count:128*400)
        var frequency = [Float](repeating:0,count:128*402)
        var energy = [Float](repeating:0,count:201*128)
        var mel = [Float](repeating:0,count:128*128)
        var maximum: Float = -10
        for base in stride(from:0,to:frames,by:128) {
            try Task.checkCancellation()
            let count = min(128,frames-base)
            for i in 0..<count {
                for j in 0..<400 {
                    var source = abs((i+base)*160+j-200)
                    if source >= 480000 { source = 959998-source }
                    samples[i*400+j] = source < speech.count ? speech[source] : 0
                }
            }
            vDSP_mmul(samples,1,transform,1,&frequency,1,vDSP_Length(count),402,400)
            for i in 0..<count {
                for k in 0...200 {
                    let r = frequency[i*402+k], im = frequency[i*402+201+k]
                    energy[k*count+i] = r*r + im*im
                }
            }
            vDSP_mmul(bank,1,energy,1,&mel,1,128,vDSP_Length(count),201)
            for k in 0..<128 {
                for i in 0..<count {
                    let value = log10(max(1e-10,mel[k*count+i]))
                    maximum = max(maximum,value)
                    result[k*3000+base+i] = value
                }
            }
        }
        for i in result.indices { result[i] = (max(maximum-8,result[i])+4)/4 }
        return result
    }
}
