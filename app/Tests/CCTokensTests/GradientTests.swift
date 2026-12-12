import CCTokens
import Testing

/// The colours between a gradient's stops, as CSS mixes them: in sRGB as the bytes hold it,
/// each colour premultiplied by its alpha.
@Suite struct GradientTests {
    @Test func theMiddleOfAGradientIsTheSRGBMidpointOfItsStops() throws {
        // CSS draws linear-gradient(135deg, #3400F0, #70B2FF) with (82, 89, 248) at its middle.
        let hero = CCGradientToken.gradientHero.value.light
        let first = try #require(hero.stops.first?.color)
        let last = try #require(hero.stops.last?.color)
        #expect(first.mixed(with: last, at: 0.5) == CCRGBA(red: 82, green: 89, blue: 248, alpha: 1))
        #expect(first.mixed(with: last, at: 0) == first)
        #expect(first.mixed(with: last, at: 1) == last)
        // A quarter of the way: 52 + 60/4, 0 + 178/4, 240 + 15/4.
        #expect(first.mixed(with: last, at: 0.25) == CCRGBA(red: 67, green: 45, blue: 244, alpha: 1))
    }

    @Test func aColourMixesWithAClearOneAsCSSPremultipliesIt() {
        // linear-gradient(red, transparent) is red all the way, its alpha falling: the
        // transparent stop's black does not darken it.
        let red = CCRGBA(red: 255, green: 0, blue: 0, alpha: 1)
        let clear = CCRGBA(red: 0, green: 0, blue: 0, alpha: 0)
        #expect(red.mixed(with: clear, at: 0.5) == CCRGBA(red: 255, green: 0, blue: 0, alpha: 0.5))
        #expect(clear.mixed(with: clear, at: 0.5) == clear)
    }

    @Test func cssStopsPutTheColoursCSSDrawsBetweenTheTokensStops() throws {
        for token in CCGradientToken.allCases {
            for theme in CCTheme.allCases {
                let gradient = token.value[theme]
                let stops = gradient.cssStops(steps: 16)
                #expect(stops.count == (gradient.stops.count - 1) * 16 + 1, "\(token.rawValue)")
                // The token's own stops are among them, where the token puts them.
                for (index, stop) in gradient.stops.enumerated() {
                    #expect(stops[index * 16] == stop, "\(token.rawValue) stop \(index)")
                }
                // Each one between is the mix CSS draws at its place.
                for (index, stop) in stops.enumerated() {
                    let pair = min(index / 16, gradient.stops.count - 2)
                    let (from, to) = (gradient.stops[pair], gradient.stops[pair + 1])
                    let fraction = (stop.location - from.location) / (to.location - from.location)
                    #expect(stop.color == from.color.mixed(with: to.color, at: fraction), "\(token.rawValue) \(index)")
                }
                #expect(zip(stops, stops.dropFirst()).allSatisfy { $0.location < $1.location }, "\(token.rawValue)")
            }
        }
        // gradient-hero's middle stop is CSS's middle.
        let hero = CCGradientToken.gradientHero.value.light.cssStops(steps: 16)
        #expect(hero[8].location == 0.5)
        #expect(hero[8].color == CCRGBA(red: 82, green: 89, blue: 248, alpha: 1))
    }
}
