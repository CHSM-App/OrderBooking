/** @type {import('tailwindcss').Config} */
export default {
  content: ['./index.html', './src/**/*.{js,jsx,ts,tsx}'],
  theme: {
    extend: {
      colors: {
        // RetailPulse brand — matched to the mobile app's warm-orange UI.
        brand: {
          50: '#fff6ef',
          100: '#ffe9d6',
          200: '#ffcea6',
          300: '#fcac6f',
          400: '#f4914a',
          500: '#ef7a34', // primary — the app header/CTA orange
          600: '#e2691f',
          700: '#bd521a',
          800: '#96421d',
          900: '#79381c',
        },
        ink: {
          DEFAULT: '#1a2233',
          soft: '#3a4355',
          muted: '#7a8ba8',
        },
      },
      fontFamily: {
        display: ['"Sora"', 'sans-serif'],
        body: ['"DM Sans"', 'sans-serif'],
        mono: ['"JetBrains Mono"', 'monospace'],
      },
      boxShadow: {
        card: '0 10px 30px -12px rgba(26, 34, 51, 0.12)',
        'card-lg': '0 24px 60px -20px rgba(26, 34, 51, 0.18)',
        glow: '0 20px 50px -12px rgba(239, 122, 52, 0.45)',
      },
      backgroundImage: {
        'brand-gradient': 'linear-gradient(135deg, #f4914a 0%, #ef7a34 55%, #e2691f 100%)',
      },
      keyframes: {
        'fade-up': {
          from: { opacity: '0', transform: 'translateY(24px)' },
          to: { opacity: '1', transform: 'translateY(0)' },
        },
        float: {
          '0%, 100%': { transform: 'translateY(0)' },
          '50%': { transform: 'translateY(-14px)' },
        },
        'grid-pan': {
          from: { backgroundPosition: '0 0' },
          to: { backgroundPosition: '48px 48px' },
        },
      },
      animation: {
        'fade-up': 'fade-up 0.7s cubic-bezier(0.22, 1, 0.36, 1) both',
        float: 'float 6s ease-in-out infinite',
        'grid-pan': 'grid-pan 20s linear infinite',
      },
    },
  },
  plugins: [],
}
