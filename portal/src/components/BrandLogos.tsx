interface LogoProps {
  size?: number;
}

/** Orange wordmark: orange tile, white lowercase "orange" with a TM. */
export function OrangeLogo({ size = 44 }: LogoProps) {
  return (
    <div
      className="brand-tile orange-tile"
      style={{ width: size, height: size, borderRadius: size * 0.2 }}
      role="img"
      aria-label="Orange"
    >
      <div className="orange-word" style={{ fontSize: size * 0.23 }}>
        orange
        <sup style={{ fontSize: size * 0.085 }}>TM</sup>
      </div>
    </div>
  );
}

/** Airtel Africa mark: red tile, white crescent over "airtel" / "africa". */
export function AirtelLogo({ size = 44 }: LogoProps) {
  return (
    <div
      className="brand-tile airtel-tile"
      style={{ width: size, height: size, borderRadius: size * 0.2, padding: size * 0.1 }}
      role="img"
      aria-label="Airtel Africa"
    >
      <span className="airtel-mark" style={{ width: size * 0.4, height: size * 0.24 }}>
        <span className="airtel-crescent" />
      </span>
      <span className="airtel-word" style={{ fontSize: size * 0.25 }}>
        airtel
      </span>
      <span className="airtel-sub" style={{ fontSize: size * 0.135 }}>
        africa
      </span>
    </div>
  );
}

export function BrandLogos({ size = 44, gap = 10 }: { size?: number; gap?: number }) {
  return (
    <div className="brand-pair" style={{ gap }}>
      <OrangeLogo size={size} />
      <AirtelLogo size={size} />
    </div>
  );
}
