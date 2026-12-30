import Foundation
import CoreGraphics
import ImageIO

// The five rounded stems echo Swaram's in-app wordmark.
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8,
                        bytesPerRow: 4096, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func gradient(_ a: [CGFloat], _ b: [CGFloat]) -> CGGradient {
    CGGradient(colorSpace: space, colorComponents: a + [1] + b + [1], locations: [0,1], count: 2)!
}
let bg = gradient([1,0.47,0.27], [0.91,0.20,0.11])
context.drawLinearGradient(bg, start: CGPoint(x: 512, y: 1024), end: CGPoint(x: 512, y: 0), options: [])
context.setShadow(offset: CGSize(width: 0, height: -10), blur: 20,
                  color: CGColor(red: 0.46, green: 0.11, blue: 0, alpha: 0.25))
context.setFillColor(red: 1, green: 0.98, blue: 0.89, alpha: 1)
for (index, height) in [168, 414, 622, 364, 147].enumerated() {
    let rect = CGRect(x: 165 + index * 149, y: 512 - height/2, width: 98, height: height)
    context.addPath(CGPath(roundedRect: rect, cornerWidth: 49, cornerHeight: 49, transform: nil))
    context.fillPath()
}
let output = URL(fileURLWithPath: "App/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
let destination = CGImageDestinationCreateWithURL(output as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(destination, context.makeImage()!, nil)
precondition(CGImageDestinationFinalize(destination))
