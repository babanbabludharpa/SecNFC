import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

// Where the Spring backend runs. Override without editing this file:
//   BACKEND_URL=http://192.168.1.20:8080 npm run dev
const backendTarget = process.env.BACKEND_URL?.trim() || 'http://localhost:8080';

// The portal calls /api/... on its own origin and Vite forwards it to Spring.
// Same-origin keeps the browser free of CORS and mixed-content failures.
const proxy = {
  '/api': { target: backendTarget, changeOrigin: true },
  '/actuator': { target: backendTarget, changeOrigin: true },
};

export default defineConfig({
  plugins: [react()],
  server: {
    host: '0.0.0.0',
    port: 3000,
    strictPort: true,
    proxy,
  },
  preview: {
    host: '0.0.0.0',
    port: 3000,
    strictPort: true,
    proxy,
  },
});
