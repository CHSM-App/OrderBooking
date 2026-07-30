import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import path from 'path'

export default defineConfig({
  plugins: [react()],
  // Dev server proxies /api and other backend routes to the Express backend so
  // the landing page can talk to the same origin locally.
  server: {
    proxy: {
      '/api': 'http://localhost:8000',
    },
  },
  build: {
    // Output into backend/public so Express serves the landing page on the same
    // domain (orderbooking.vengurlatech.com). emptyOutDir is FALSE so the build
    // does not delete the hand-authored superadmin panel that also lives here
    // (dashboard.html, admin.js, superadmin_login.html, Logo-removebg-preview.png).
    // Vite's hashed JS/CSS all go under public/assets, which it owns; only
    // index.html at the root is overwritten each build.
    outDir: path.resolve(__dirname, '../backend/public'),
    emptyOutDir: false,
  },
})
