import AppKit

// Vector artwork for the Dock, at Apple's standard optical inset.
let img = NSImage(size:NSSize(width:1024,height:1024))
img.lockFocus()
let b = NSBezierPath(roundedRect:NSRect(x:99,y:99,width:826,height:826),xRadius:187,yRadius:187)
func ink(_ hex: Int) -> NSColor {
    NSColor(srgbRed:CGFloat(hex>>16)/255,green:CGFloat(hex>>8 & 255)/255,blue:CGFloat(hex&255)/255,alpha:1)
}
func disk(_ x: CGFloat,_ y: CGFloat,_ r: CGFloat,_ c: Int) {
    ink(c).setFill()
    NSBezierPath(ovalIn:CGRect(x:x-r,y:y-r,width:2*r,height:2*r)).fill()
}
let shadow = NSShadow()
shadow.shadowOffset = NSSize(width:0,height:-10)
shadow.shadowBlurRadius = 16
shadow.shadowColor = NSColor.black.withAlphaComponent(0.34)
NSGraphicsContext.saveGraphicsState()
shadow.set()
ink(0x101935).setFill()
b.fill()
NSGraphicsContext.restoreGraphicsState()
b.addClip()
NSGradient(colors:[ink(0x14204a),ink(0x523066),ink(0xee7359)])!.draw(in:b,angle:-78)
disk(594,543,256,0xffd190)
disk(556,567,247,0x21204a)
func ribbon(_ p: [CGPoint],_ colors: [Int]) {
    let v = NSBezierPath()
    v.move(to:p[0])
    for i in stride(from:1,to:p.count,by:3) { v.curve(to:p[i+2],controlPoint1:p[i],controlPoint2:p[i+1]) }
    v.close()
    NSGradient(colors:colors.map(ink))!.draw(in:v,angle:115)
    ink(0xffdda4).setStroke()
    v.lineWidth=4
    v.stroke()
}
func pt(_ x: CGFloat,_ y: CGFloat) -> CGPoint { CGPoint(x:x,y:y) }
ribbon([pt(311,525),pt(389,688),pt(730,687),pt(841,831),pt(795,669),pt(578,549),pt(311,525)], [0xff662e,0xffd8b7])
ribbon([pt(678,480),pt(780,445),pt(763,290),pt(851,247),pt(760,236),pt(686,299),pt(678,480)], [0xf33313,0xffdb7e])
ribbon([pt(701,489),pt(590,271),pt(412,349),pt(390,179),pt(495,271),pt(722,163),pt(701,489)], [0xff592f,0xffedc3])
ribbon([pt(202,476),pt(258,637),pt(578,710),pt(704,462),pt(552,510),pt(340,290),pt(202,476)], [0xff4928,0xffead0,0xfff9cf])
ribbon([pt(372,490),pt(340,390),pt(278,361),pt(245,282),pt(383,331),pt(447,401),pt(372,490)], [0xe32a18,0xffc489])
disk(288,505,34,0xffbe63)
disk(288,505,26,0x171b3f)
disk(280,512,9,0xffffed)
for (x,y,s): (CGFloat,CGFloat,CGFloat) in [(341,713,35),(256,665,13),(520,748,15),(786,571,12)] {
    let p = NSBezierPath()
    p.move(to:pt(x,y+s*1.42))
    for (a,c) in [(0.22,0.26),(1.0,0.0),(0.22,-0.26),(0.0,-1.42),(-0.22,-0.26),(-1.0,0.0),(-0.22,0.26)] {
        p.line(to:pt(x+CGFloat(a)*s,y+CGFloat(c)*s))
    }
    ink(0xffefd2).setFill()
    p.fill()
}
img.unlockFocus()
let data = NSBitmapImageRep(data:img.tiffRepresentation!)!.representation(using:.png,properties:[:])!
try data.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
