// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreGraphics

// Stable scene IDs preserve the selected slot across upgrades. The palettes,
// silhouettes and lighting are drawn from scratch, without texture inputs.
private struct Landscape {
    let art = Canvas(width: 1200, height: 750, scale: 2.4)
    let slot: Int
    private var state: UInt64
    init(slot: Int) { self.slot = slot; state = UInt64(97 * slot + 13) }

    mutating func sample() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(state >> 32) / 4294967296.0
    }
    mutating func paint() {
        // Sky at zenith and horizon, distant and near silhouettes, water and sun.
        let palettes = [
            [0x225471,0xf1d49b,0x729b97,0x244c4b,0x478984,0xffedc5],
            [0x4b4b83,0xf3a878,0x946378,0x372c55,0x664970,0xffebae],
            [0x1b5182,0x89d6dd,0x347992,0x102d54,0x168dac,0xfff2c7],
            [0x354066,0xe1a49f,0x765680,0x243152,0x527996,0xffc394],
            [0x192555,0xf5bfca,0x7776a1,0x282f56,0x8e9abb,0xffedf0],
            [0x201c46,0xdc918b,0x9f6188,0x393264,0x8572a2,0xffc39c],
            [0x183947,0x95cabb,0x447c84,0x102e3c,0x237577,0xffeabe],
            [0x1f315c,0xc57c81,0x714870,0x1e2847,0x39496e,0xfbb58c],
            [0x142038,0x4e87a9,0x365776,0x101f39,0x1c5274,0xffe3b1],
            [0x431c4d,0xeb8276,0x864777,0x301c48,0x703764,0xffb18c],
            [0x16355c,0x7696bf,0x446386,0x1d334d,0x99acc6,0xffda98],
            [0x192440,0xb5796c,0x704755,0x211d34,0x956773,0xffbe72]
        ]
        let p = palettes[slot], coast = slot == 2 || slot == 3
        let city = (7...9).contains(slot), winter = slot >= 10 || slot == 4
        let horizon: CGFloat = city ? 505 : (coast ? 355 : 445)
        let sunX: CGFloat = [735,765,600,810,606,820,625,395,747,455,800,724][slot]
        let sunY: CGFloat = [200,224,225,307,215,175,170,288,172,320,163,188][slot]
        let radius: CGFloat = city ? 73 : (coast ? 44 : 61)
        art.gradient([p[0], p[1]], from: .zero, to: CGPoint(x: 0, y: horizon + 35))
        if winter || city || slot == 5 {
            for _ in 0..<250 { art.circle(sample()*1200, sample()*315, 0.45 + sample()*1.25, 0xffffff, sample()*0.7) }
        }
        for i in 1...6 { art.circle(sunX, sunY, radius * (1 + 0.17 * CGFloat(i)), p[5], 0.045) }
        art.circle(sunX, sunY, radius, p[5], 0.95)
        for _ in 0..<26 {
            let y = 135 + sample()*200
            art.rect(sample()*1200, y, 24 + sample()*214, 0.8 + sample()*2, p[5], 0.19)
        }
        for k in 0..<3 {
            var points: [(CGFloat,CGFloat)] = [(0, horizon + 2)]
            let base = horizon - CGFloat(3-k) * (coast ? 10 : 46)
            var x: CGFloat = -45
            while x < 1340 {
                let amplitude: CGFloat = coast ? 28 : 113
                let y = base - amplitude * (0.1 + sample()*0.6 + 0.3*sin(x/93+CGFloat(k)))
                points.append((x, y))
                x += 60 + sample()*86
            }
            points += [(1320,horizon+2)]
            art.polygon(points, k == 2 ? p[3] : p[2], 0.49 + 0.17 * CGFloat(k))
            if !city && !coast && k == 1 {
                for i in 2..<(points.count-2) {
                    let (x,y) = points[i]
                    let (l,a) = points[i-1], (r,b) = points[i+1]
                    guard y < a && y < b else { continue }
                    art.polygon([(x,y),(x+(r-x)*0.5,y+(b-y)*0.5),(x+7,y+10),(x-3,y+20),
                                 (x-12,y+12),(x+(l-x)*0.52,y+(a-y)*0.52)], p[5], 0.79)
                }
            }
        }
        if city {
            for i in 0..<50 {
                let x = CGFloat(i)*25, w = 21 + sample()*32
                let height = 80 + sample()*165 + (i%11 == 0 ? 75 : 0)
                art.rect(x, horizon-height, w, height, p[3])
                art.rect(x, horizon-height, w*0.25, height, p[2], 0.5)
                if i % 7 == 1 { art.rect(x+13, horizon-height-45, 2, 48, p[3]) }
                for row in 1..<Int(height/12) {
                    for col in 1..<Int(w/8) where sample() < 0.36 {
                        art.rect(x + CGFloat(col*8), horizon - CGFloat(row*12), 3, 4, p[5], 0.25 + sample()*0.68)
                    }
                }
            }
        }
        art.gradientBelow(horizon, colors: [p[4],p[3]])
        for _ in 0..<870 {
            let d = sample(), x = sample()*1200
            let lit = abs(x-sunX) < 6 + sample() * (40 + d*120)
            art.rect(x, horizon + d*(750-horizon), (1+sample()*21)*(0.5+d), 0.7+d*1.7,
                     lit || (city && sample() < 0.25) ? p[5] : p[1], lit ? 0.72 : 0.19)
        }
        if coast {
            for j in 0..<3 {
                let x = CGFloat(j)*112+450, y = horizon+34+CGFloat((j+slot)%3)*39
                art.polygon([(x-23,y),(x+17,y),(x+11,y+6),(x-17,y+6)],p[3])
                art.polygon([(x-2,y-4),(x-2,y-50),(x-20,y-4)],0xfff4dc,0.94)
                art.polygon([(x+1,y-4),(x+1,y-39),(x+15,y-4)],p[5])
            }
        }
        for k in 0..<3 {
            let y = CGFloat(k)*56 + (winter ? 463 : 563)
            var bank = [(CGFloat,CGFloat)]()
            for i in 0...60 {
                let x = CGFloat(i)*20
                let h = y + 48*sin(x/227+CGFloat(k+slot)) + 27*sin(x/136)
                bank.append((x, h))
                if !coast && (!city || k == 2) && (i < 14 || i > 46 || (winter && k == 0)) {
                    pine(x,h, (0.3 + sample()) * CGFloat(80 + 43*k), p[3], winter)
                }
            }
            bank += [(1200,750),(0,750)]
            art.polygon(bank, winter && k < 2 ? p[4] : p[3], k == 2 ? 1 : 0.71)
        }
        if slot >= 10 {
            let count = slot == 10 ? 5 : 1
            for j in 0..<count {
                let x = count == 1 ? 700 : 280 + CGFloat(j*145)
                let y = count == 1 ? 532 : 505 + CGFloat(j%2)*55
                house(x,y,count == 1 ? 1.35 : 0.8,p)
            }
        }
        if winter {
            for _ in 0..<380 { art.circle(sample()*1200, sample()*750, 0.55+sample()*1.7, 0xffffff, 0.19+sample()*0.61) }
        }
    }
    private func pine(_ x: CGFloat, _ y: CGFloat, _ h: CGFloat, _ c: Int, _ snow: Bool) {
        art.rect(x-h*0.018,y-h*0.55,h*0.036,h*0.59,c)
        for i in 0..<4 {
            let w = h*(0.11+CGFloat(i)*0.038), top = y-h*(1-CGFloat(i)*0.17)
            art.polygon([(x,top),(x+w,top+h*0.39),(x,top+h*0.34),(x-w,top+h*0.39)],c)
            if snow { art.polygon([(x,top),(x-w,top+h*0.39),(x-w*0.18,top+h*0.17)],0xcee8fb,0.32) }
        }
    }
    private func house(_ x: CGFloat, _ y: CGFloat, _ scale: CGFloat, _ p: [Int]) {
        art.ctx.saveGState()
        defer { art.ctx.restoreGState() }
        art.ctx.translateBy(x: x, y: y)
        art.ctx.scaleBy(x: scale, y: scale)
        art.rect(-65,-64,136,65,p[3])
        art.rect(32,-112,12,48,p[3])
        art.polygon([(-80,-58),(-22,-122),(29,-58)],p[3])
        art.polygon([(-22,-122),(34,-58),(85,-58),(35,-122)],p[2])
        art.polygon([(-83,-58),(-22,-128),(36,-128),(88,-58),(38,-58),(-22,-117),(-72,-58)],0xe3edf1)
        for a: CGFloat in [-44,-11,38] {
            for b: CGFloat in [0,10] { for d: CGFloat in [0,14] {
                art.rect(a+b,-43+d,8,12,p[5])
            }}
            art.circle(a+9,-31,27,p[5],0.08)
        }
        for i in 0..<15 { art.circle(CGFloat(i*10)-65,-58,2,p[5]) }
    }
}

private extension Canvas {
    func gradientBelow(_ y: CGFloat, colors: [Int]) {
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: y, width: 1200, height: 750-y))
        gradient(colors, from: CGPoint(x: 0,y: y), to: CGPoint(x: 0,y: 750))
        ctx.restoreGState()
    }
}

func renderBackgrounds(in folder: URL) throws {
    for (slot, name) in ["A1","A2","B1","B2","C1","C2","D1","D2","E1","E2","F1","F2"].enumerated() {
        try autoreleasepool {
            var scene = Landscape(slot: slot)
            scene.paint()
            try scene.art.save(folder.appendingPathComponent(name + ".png"))
        }
    }
}
