import StarkLabCore

/// Derives colour from the blended profile, so colour eases along with motion.
struct ReactorPalette {
    let accent: RGB
    /// A lighter companion for highlights and the core.
    let highlight: RGB

    init(profile: ReactorProfile) {
        let energy = (profile.glow - 0.55) / 0.45  // 0 at idle, 1 when speaking.
        accent = Theme.electricBlueRGB
            .mixed(with: Theme.cyanRGB, 0.25 + 0.75 * energy)
            .mixed(with: Theme.indigoRGB, profile.orbit * 0.85)
        highlight = accent.mixed(with: RGB(1, 1, 1), 0.62)
    }
}
