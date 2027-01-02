import CoreGraphics

/// Where each cutout sits in its background, as fractions of the art. Written by art/backgrounds/glow.py.
enum GlowFrames {
    static let all: [String: CGRect] = [
        "glow-all": CGRect(x: 0.39695, y: 0.41608, width: 0.44784, height: 0.07453),
        "swell-all": CGRect(x: 0.55089, y: 0.4196, width: 0.20356, height: 0.0939),
        "glow-beach": CGRect(x: 0.00127, y: 0.24941, width: 0.99873, height: 0.73592),
        "glow-city": CGRect(x: 0.02036, y: 0.46009, width: 0.97583, height: 0.53991),
        "glow-driving": CGRect(x: 0.29898, y: 0.47124, width: 0.70102, height: 0.06162),
        "glow-gym": CGRect(x: 0.23791, y: 0.45481, width: 0.46692, height: 0.07277),
        "glow-home": CGRect(x: 0.46565, y: 0.34683, width: 0.23664, height: 0.14495),
        "glow-mountain": CGRect(x: 0.16539, y: 0.28286, width: 0.65903, height: 0.23592),
        "glow-nightlife": CGRect(x: 0.00127, y: 0.26878, width: 0.99873, height: 0.48122),
        "glow-park": CGRect(x: 0.56616, y: 0.30282, width: 0.43384, height: 0.15669),
        "glow-rainy": CGRect(x: 0.76463, y: 0.54049, width: 0.23537, height: 0.04754),
        "glow-restaurant": CGRect(x: 0.52672, y: 0.38674, width: 0.35115, height: 0.06984),
        "glow-snowy": CGRect(x: 0.09288, y: 0.40845, width: 0.80025, height: 0.23239),
        "glow-store": CGRect(x: 0.02036, y: 0.3662, width: 0.97583, height: 0.45951),
        "glow-street": CGRect(x: 0.00127, y: 0.47887, width: 0.87277, height: 0.32805),
        "glow-town": CGRect(x: 0.19338, y: 0.38908, width: 0.75954, height: 0.08451),
        "glow-traveling": CGRect(x: 0.0, y: 0.39789, width: 0.39949, height: 0.26174),
        "glow-water": CGRect(x: 0.00127, y: 0.38087, width: 0.99873, height: 0.37911),
        "glow-work": CGRect(x: 0.75573, y: 0.36972, width: 0.12468, height: 0.04988),
        "glow-flat-all": CGRect(x: 0.18193, y: 0.41667, width: 0.60178, height: 0.10035),
        "swell-flat-all": CGRect(x: 0.3855, y: 0.41843, width: 0.27735, height: 0.12911),
        "glow-flat-home": CGRect(x: 0.243, y: 0.34918, width: 0.33969, height: 0.21127),
        "glow-flat-restaurant": CGRect(x: 0.33969, y: 0.35446, width: 0.52926, height: 0.10622),
        "glow-flat-town": CGRect(x: 0.19593, y: 0.38967, width: 0.75954, height: 0.08275),
        "glow-flat-work": CGRect(x: 0.67048, y: 0.43838, width: 0.1743, height: 0.06162),
        "glow-outlined-all": CGRect(x: 0.18193, y: 0.41667, width: 0.6056, height: 0.10035),
        "swell-outlined-all": CGRect(x: 0.3855, y: 0.41843, width: 0.27735, height: 0.12911),
        "glow-outlined-home": CGRect(x: 0.243, y: 0.35153, width: 0.33969, height: 0.20892),
        "glow-outlined-restaurant": CGRect(x: 0.33969, y: 0.35446, width: 0.52926, height: 0.10446),
        "glow-outlined-town": CGRect(x: 0.19338, y: 0.3885, width: 0.75954, height: 0.08509),
        "glow-outlined-work": CGRect(x: 0.6743, y: 0.44131, width: 0.16539, height: 0.05634),
    ]
}
