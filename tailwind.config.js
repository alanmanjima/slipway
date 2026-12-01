/** @type {import('tailwindcss').Config} */
export default {
  content: [
    './index.html',
    './src/**/*.{js,ts,jsx,tsx}',
  ],
  theme: {
    extend: {
      colors: {
        bg: '#0a1424',
        surface: '#101f35',
        raised: '#172b46',
        line: 'rgba(255,255,255,0.08)',
        ink: '#f3f6fa',
        'ink-2': '#cbd6e4',
        muted: '#8a9bb2',
        accent: '#acc6e9',
        up: '#7fd8a0',
        down: '#ef7b88',
      },
      fontFamily: {
        sans: ['"DM Sans"', 'sans-serif'],
        display: ['"Space Grotesk"', 'sans-serif'],
        mono: ['"JetBrains Mono"', 'Menlo', 'monospace'],
      },
    },
  },
  plugins: [],
}
