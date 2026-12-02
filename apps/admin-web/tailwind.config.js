/** @type {import('tailwindcss').Config} */
export default {
  content: ["./index.html", "./src/**/*.{ts,tsx}"],
  theme: {
    extend: {
      fontFamily: {
        sans: ["Inter", "system-ui", "-apple-system", "BlinkMacSystemFont", "Segoe UI", "sans-serif"],
        mono: ["JetBrains Mono", "ui-monospace", "SFMono-Regular", "monospace"],
      },
      colors: {
        civic: {
          50: "#eef4fa",
          100: "#d5e2f1",
          600: "#174b87",
          700: "#0f2d52",
          900: "#091e38",
        },
        gov: {
          navy: "#0f2d52",
          teal: "#0f4c5c",
          saffron: "#c26d10",
          emerald: "#047857",
        },
      },
    },
  },
  plugins: [],
};
