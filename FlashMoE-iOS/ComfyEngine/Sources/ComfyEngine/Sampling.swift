// ComfyUI's sampling for flow-matching models (comfy/samplers.py,
// comfy/model_sampling.py, comfy/k_diffusion/sampling.py): the shifted sigma
// table, schedulers, samplers, CFG and the KSampler flow around them. Scalar
// math is float32 where PyTorch's is, so sigmas match exactly.
import Foundation
import MLX

/// A model's latent space as the sampler sees it (comfy/latent_formats.py).
public struct LatentFormat: Sendable {
    public let channels: Int
    public let scale: Float
    public let shift: Float
    /// Pixels per latent cell.
    public let downscale: Int

    public static let flux = LatentFormat(channels: 16, scale: 0.3611, shift: 0.1159, downscale: 8)
    public static let flux2 = LatentFormat(channels: 128, scale: 1, shift: 0, downscale: 16)

    public func processIn(_ x: MLXArray) -> MLXArray { scale == 1 && shift == 0 ? x : (x - shift) * scale }
    public func processOut(_ x: MLXArray) -> MLXArray { scale == 1 && shift == 0 ? x : x / scale + shift }
}

/// ModelSamplingDiscreteFlow (SD3, AuraFlow, Z-Image, MOSS-Image) or ModelSamplingFlux
/// (FLUX), both with ComfyUI's CONST (rectified flow) prediction.
public struct FlowSampling: Sendable {
    public var shift: Float
    public var multiplier: Float
    /// ModelSamplingFlux: σ(t) = e^μ / (e^μ + (1/t − 1)) over 10000 steps, timestep = σ.
    public let isFlux: Bool
    let fluxMu: Double
    /// sigma at timesteps 1…1000 (1…10000 for FLUX), float32 like ComfyUI's buffer.
    public let sigmas: [Float]

    public init(shift: Float, multiplier: Float = 1.0) {
        self.shift = shift
        self.multiplier = multiplier
        isFlux = false
        fluxMu = 0
        sigmas = (1...1000).map { i in
            Self.timeSNRShift(shift, (Float(i) / 1000 * multiplier) / multiplier)
        }
    }

    /// ModelSamplingFlux with shift μ (FLUX.2: 2.02).
    public init(fluxShift mu: Double) {
        shift = Float(mu)
        multiplier = 1
        isFlux = true
        fluxMu = mu
        sigmas = (1...10000).map { Self.fluxTimeShift(mu, Float($0) / 10000) }
    }

    static func timeSNRShift(_ alpha: Float, _ t: Float) -> Float {
        if alpha == 1 { return t }
        return alpha * t / (1 + (alpha - 1) * t)
    }

    /// ComfyUI's flux_time_shift(μ, 1, t) on a float32 t (e^μ in double, then float32).
    static func fluxTimeShift(_ mu: Double, _ t: Float) -> Float {
        let e = Float(Foundation.exp(mu))
        return e / (e + (1 / t - 1))
    }

    public var sigmaMin: Float { sigmas[0] }
    public var sigmaMax: Float { sigmas[sigmas.count - 1] }
    public func timestep(_ sigma: Float) -> Float { isFlux ? sigma : sigma * multiplier }
    public func sigma(_ timestep: Float) -> Float {
        isFlux ? Self.fluxTimeShift(fluxMu, timestep) : Self.timeSNRShift(shift, timestep / multiplier)
    }

    // CONST
    public func denoised(output: MLXArray, input: MLXArray, sigma: Float) -> MLXArray { input - output * sigma }
    public func noiseScaling(sigma: Float, noise: MLXArray, latent: MLXArray) -> MLXArray {
        sigma * noise + (1 - sigma) * latent
    }
    public func inverseNoiseScaling(sigma: Float, latent: MLXArray) -> MLXArray { latent / (1 - sigma) }
}

public enum Scheduler: String, CaseIterable, Sendable {
    case simple, normal, sgm_uniform, karras, exponential, ddim_uniform, beta, linear_quadratic, kl_optimal

    /// Schedulers this engine computes (the rest stay in the menu greyed out by validation).
    public static let supported: [Scheduler] = [.simple, .normal, .sgm_uniform, .karras, .exponential, .linear_quadratic, .kl_optimal]

    public func sigmas(_ ms: FlowSampling, steps: Int) throws -> [Float] {
        switch self {
        case .simple:
            let ss = Double(ms.sigmas.count) / Double(steps)
            var out = (0..<steps).map { ms.sigmas[ms.sigmas.count - 1 - Int(Double($0) * ss)] }
            out.append(0)
            return out
        case .normal, .sgm_uniform:
            let start = ms.timestep(ms.sigmaMax), end = ms.timestep(ms.sigmaMin)
            var n = steps, appendZero = true
            var ts: [Float]
            if self == .sgm_uniform {
                ts = Array(Self.linspace(start, end, steps + 1).dropLast())
            } else {
                if abs(ms.sigma(end)) <= 0.00001 { n += 1; appendZero = false }
                ts = Self.linspace(start, end, n)
            }
            var out = ts.map { ms.sigma($0) }
            if appendZero { out.append(0) }
            return out
        case .karras:
            let rho: Double = 7
            let minInv = Float(Foundation.pow(Double(ms.sigmaMin), 1 / rho))
            let maxInv = Float(Foundation.pow(Double(ms.sigmaMax), 1 / rho))
            var out = Self.linspace(0, 1, steps).map { r in Foundation.pow(maxInv + r * (minInv - maxInv), Float(rho)) }
            out.append(0)
            return out
        case .exponential:
            let a = Float(Foundation.log(Double(ms.sigmaMax))), b = Float(Foundation.log(Double(ms.sigmaMin)))
            var out = Self.linspace(a, b, steps).map { Foundation.exp($0) }
            out.append(0)
            return out
        case .linear_quadratic:
            // comfy linear_quadratic_schedule (threshold_noise 0.025, linear_steps = steps/2)
            if steps == 1 { return [1, 0].map { $0 * ms.sigmaMax } }
            let thresholdNoise = 0.025
            let linearSteps = steps / 2
            var schedule = (0..<linearSteps).map { Double($0) * thresholdNoise / Double(linearSteps) }
            let thresholdStepDiff = Double(linearSteps) - thresholdNoise * Double(steps)
            let quadraticSteps = steps - linearSteps
            let quadraticCoef = thresholdStepDiff / (Double(linearSteps) * Double(quadraticSteps * quadraticSteps))
            let linearCoef = thresholdNoise / Double(linearSteps) - 2 * thresholdStepDiff / Double(quadraticSteps * quadraticSteps)
            let constant = quadraticCoef * Double(linearSteps * linearSteps)
            schedule += (linearSteps..<steps).map { (i: Int) -> Double in quadraticCoef * Double(i * i) + linearCoef * Double(i) + constant }
            schedule.append(1)
            return schedule.map { Float(1 - $0) * ms.sigmaMax }
        case .kl_optimal:
            // comfy kl_optimal_scheduler: tan(lerp(atan(σmax), atan(σmin), i/steps)), then 0
            let aMax = Foundation.atan(Double(ms.sigmaMax)), aMin = Foundation.atan(Double(ms.sigmaMin))
            var out = (0..<steps).map { i -> Float in
                let t = Double(i) / Double(max(steps - 1, 1))
                return Float(Foundation.tan(t * aMin + (1 - t) * aMax))
            }
            out.append(0)
            return out
        case .ddim_uniform, .beta:
            throw EngineError.unsupported("The \(rawValue) scheduler isn't available on the phone yet. Use simple, normal or sgm_uniform.")
        }
    }

    /// torch.linspace in float32: start + i·step for the first half, end − (n−1−i)·step for the rest.
    static func linspace(_ start: Float, _ end: Float, _ n: Int) -> [Float] {
        if n <= 0 { return [] }
        if n == 1 { return [start] }
        let step = (end - start) / Float(n - 1)
        let half = n / 2
        return (0..<n).map { i in i < half ? start + step * Float(i) : end - step * Float(n - 1 - i) }
    }
}

/// ComfyUI's Flux2Scheduler (comfy_extras/nodes_flux.py): a resolution- and step-dependent
/// shift μ, then σ = e^μ / (e^μ + (1/t − 1)) for t = linspace(1, 0, steps + 1).
public enum Flux2Schedule {
    public static func empiricalMu(sequenceLength seq: Int, steps: Int) -> Double {
        let a1 = 8.73809524e-05, b1 = 1.89833333
        let a2 = 0.00016927, b2 = 0.45666666
        if seq > 4300 { return a2 * Double(seq) + b2 }
        let m200 = a2 * Double(seq) + b2
        let m10 = a1 * Double(seq) + b1
        let a = (m200 - m10) / 190.0
        let b = m200 - 200.0 * a
        return a * Double(steps) + b
    }

    public static func sigmas(steps: Int, width: Int, height: Int) -> [Float] {
        // round(width·height / 256), Python's round (half to even)
        let seq = Int((Double(width * height) / 256).rounded(.toNearestOrEven))
        let mu = empiricalMu(sequenceLength: seq, steps: steps)
        return Scheduler.linspace(1, 0, steps + 1).map { FlowSampling.fluxTimeShift(mu, $0) }
    }
}

public enum SamplerName: String, CaseIterable, Sendable {
    case euler, euler_ancestral, heun, dpmpp_2m, res_multistep, lcm, ddim

    public static let supported: [SamplerName] = allCases
}

/// One step's state for previews and progress.
public struct StepInfo {
    public let step: Int
    public let total: Int
    public let denoised: MLXArray
}

/// x₀ prediction for latent x at sigma (CFG already applied).
public typealias Denoiser = (_ x: MLXArray, _ sigma: Float) throws -> MLXArray

enum Samplers {
    static func run(_ name: SamplerName, x: MLXArray, sigmas: [Float], ms: FlowSampling,
                    noise: (() -> MLXArray), denoise: Denoiser,
                    callback: (StepInfo) throws -> Void) throws -> MLXArray {
        var x = x
        let total = sigmas.count - 1
        guard total > 0 else { return x }
        switch name {
        case .euler, .ddim:
            for i in 0..<total {
                let den = try denoise(x, sigmas[i])
                try callback(StepInfo(step: i, total: total, denoised: den))
                let d = (x - den) / sigmas[i]
                x = x + d * (sigmas[i + 1] - sigmas[i])
                eval(x)
            }
        case .euler_ancestral:
            // sample_euler_ancestral_RF (CONST models), eta 1
            let eta: Float = 1
            for i in 0..<total {
                let den = try denoise(x, sigmas[i])
                try callback(StepInfo(step: i, total: total, denoised: den))
                if sigmas[i + 1] == 0 {
                    x = den
                } else {
                    let downstep = 1 + (sigmas[i + 1] / sigmas[i] - 1) * eta
                    let sigmaDown = sigmas[i + 1] * downstep
                    let alphaIp1 = 1 - sigmas[i + 1]
                    let alphaDown = 1 - sigmaDown
                    let renoise = (sigmas[i + 1] * sigmas[i + 1] - sigmaDown * sigmaDown * alphaIp1 * alphaIp1 / (alphaDown * alphaDown)).squareRoot()
                    let ratio = sigmaDown / sigmas[i]
                    x = ratio * x + (1 - ratio) * den
                    x = (alphaIp1 / alphaDown) * x + noise() * renoise
                }
                eval(x)
            }
        case .heun:
            for i in 0..<total {
                let s = sigmas[i]
                let den = try denoise(x, s)
                try callback(StepInfo(step: i, total: total, denoised: den))
                let d = (x - den) / s
                let dt = sigmas[i + 1] - s
                if sigmas[i + 1] == 0 {
                    x = x + d * dt
                } else {
                    let x2 = x + d * dt
                    let den2 = try denoise(x2, sigmas[i + 1])
                    let d2 = (x2 - den2) / sigmas[i + 1]
                    x = x + ((d + d2) / 2) * dt
                }
                eval(x)
            }
        case .dpmpp_2m:
            var old: MLXArray?
            func tFn(_ s: Float) -> Float { -Foundation.log(s) }
            for i in 0..<total {
                let den = try denoise(x, sigmas[i])
                try callback(StepInfo(step: i, total: total, denoised: den))
                let t = tFn(sigmas[i]), tNext = tFn(sigmas[i + 1])
                let h = tNext - t
                let ratio = Foundation.exp(-tNext) / Foundation.exp(-t)
                let em = Foundation.expm1(-h)
                if old == nil || sigmas[i + 1] == 0 {
                    x = ratio * x - em * den
                } else {
                    let hLast = t - tFn(sigmas[i - 1])
                    let r = hLast / h
                    let denD = (1 + 1 / (2 * r)) * den - (1 / (2 * r)) * old!
                    x = ratio * x - em * denD
                }
                old = den
                eval(x)
            }
        case .res_multistep:
            // eta 0: sigma_down = sigma_next, no noise
            var oldDenoised: MLXArray?
            var oldSigmaDown: Float = 0
            func tFn(_ s: Float) -> Float { -Foundation.log(s) }
            func phi1(_ t: Float) -> Float { Foundation.expm1(t) / t }
            func phi2(_ t: Float) -> Float { (phi1(t) - 1) / t }
            for i in 0..<total {
                let den = try denoise(x, sigmas[i])
                try callback(StepInfo(step: i, total: total, denoised: den))
                let sigmaDown = sigmas[i + 1]
                if sigmaDown == 0 || oldDenoised == nil {
                    let d = (x - den) / sigmas[i]
                    x = x + d * (sigmaDown - sigmas[i])
                } else {
                    let t = tFn(sigmas[i]), tOld = tFn(oldSigmaDown), tNext = tFn(sigmaDown), tPrev = tFn(sigmas[i - 1])
                    let h = tNext - t
                    let c2 = (tPrev - tOld) / h
                    let p1 = phi1(-h), p2 = phi2(-h)
                    var b1 = p1 - p2 / c2, b2 = p2 / c2
                    if b1.isNaN { b1 = 0 }
                    if b2.isNaN { b2 = 0 }
                    x = Foundation.exp(-h) * x + h * (b1 * den + b2 * oldDenoised!)
                }
                oldDenoised = den
                oldSigmaDown = sigmaDown
                eval(x)
            }
        case .lcm:
            for i in 0..<total {
                let den = try denoise(x, sigmas[i])
                try callback(StepInfo(step: i, total: total, denoised: den))
                x = den
                if sigmas[i + 1] > 0 { x = ms.noiseScaling(sigma: sigmas[i + 1], noise: noise(), latent: x) }
                eval(x)
            }
        }
        return x
    }
}

/// What KSampler / KSamplerAdvanced do around the sampler (comfy/sample.py, samplers.py).
public struct KSampler {
    public var steps: Int
    public var cfg: Float
    public var sampler: SamplerName
    public var scheduler: Scheduler
    public var denoise: Float = 1
    public var seed: UInt64
    public var addNoise = true
    public var startStep: Int?
    public var lastStep: Int?
    public var forceFullDenoise = true

    public init(steps: Int, cfg: Float, sampler: SamplerName, scheduler: Scheduler, seed: UInt64) {
        self.steps = steps
        self.cfg = cfg
        self.sampler = sampler
        self.scheduler = scheduler
        self.seed = seed
    }

    func sigmas(_ ms: FlowSampling) throws -> [Float] {
        var sig: [Float]
        if denoise > 0.9999 {
            sig = try scheduler.sigmas(ms, steps: steps)
        } else if denoise <= 0 {
            return []
        } else {
            let newSteps = Int(Float(steps) / denoise)
            let all = try scheduler.sigmas(ms, steps: newSteps)
            sig = Array(all.suffix(steps + 1))
        }
        if let lastStep, lastStep < sig.count - 1 {
            sig = Array(sig[0...lastStep])
            if forceFullDenoise { sig[sig.count - 1] = 0 }
        }
        if let startStep {
            if startStep < sig.count - 1 { sig = Array(sig[startStep...]) } else { return [] }
        }
        return sig
    }

    /// Samples from `latent` (raw, as EmptyLatentImage / VAEEncode give it, [B, C, H, W]).
    /// `model(x, timestep, positive?)` returns the model output; positive true = cond, false = uncond.
    /// `sigmas` replaces the scheduler's (SamplerCustomAdvanced's SIGMAS input).
    /// `mask` ([B or 1, 1, H, W], 1 = redraw): the rest stays as it is in `latent` (KSamplerX0Inpaint).
    public func sample(latent: MLXArray, format: LatentFormat, ms: FlowSampling, sigmas custom: [Float]? = nil,
                       mask: MLXArray? = nil,
                       model: (_ x: MLXArray, _ timestep: Float, _ positive: Bool) throws -> MLXArray,
                       callback: (StepInfo) throws -> Void) throws -> MLXArray {
        let sig = try custom ?? sigmas(ms)
        guard sig.count > 1 else { return latent }
        let shape = latent.shape
        let noise = addNoise ? TorchGenerator(seed: seed).randn(shape) : MLXArray.zeros(shape)
        let isEmpty = latent.abs().max().item(Float.self) == 0
        let latentIn = isEmpty ? latent : format.processIn(latent)

        let noiseGen = TorchGenerator(seed: seed &+ 1)  // default_noise_sampler on CPU: seed + 1
        let skipUncond = abs(cfg - 1) < 1e-9
        func whole(_ x: MLXArray, _ sigma: Float) throws -> MLXArray {
            let t = ms.timestep(sigma)
            let cond = ms.denoised(output: try model(x, t, true), input: x, sigma: sigma)
            if skipUncond { return cond }
            let uncond = ms.denoised(output: try model(x, t, false), input: x, sigma: sigma)
            return uncond + (cond - uncond) * cfg
        }
        let x0 = ms.noiseScaling(sigma: sig[0], noise: noise, latent: latentIn)
        var x = try Samplers.run(sampler, x: x0, sigmas: sig, ms: ms,
                                 noise: { noiseGen.randn(shape) }, denoise: { x, sigma in
            guard let mask else { return try whole(x, sigma) }
            let kept = 1 - mask
            let seen = x * mask + ms.noiseScaling(sigma: sigma, noise: noise, latent: latentIn) * kept
            return try whole(seen, sigma) * mask + latentIn * kept
        }, callback: callback)
        x = ms.inverseNoiseScaling(sigma: sig[sig.count - 1], latent: x)
        return format.processOut(x.asType(.float32))
    }
}
