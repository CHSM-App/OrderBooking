import React from 'react'
import { Play, Mail } from 'lucide-react'

const PLAY_STORE_URL =
  'https://play.google.com/store/apps/details?id=com.vengurlatech.retail_pulse'

export default function Download() {
  return (
    <section id="download" className="py-20 sm:py-24">
      <div className="container-x">
        <div className="reveal relative overflow-hidden rounded-3xl bg-brand-gradient px-8 py-14 text-center shadow-glow sm:px-16 sm:py-20">
          {/* texture */}
          <div
            className="pointer-events-none absolute inset-0 opacity-20"
            style={{
              backgroundImage:
                'radial-gradient(circle at 20% 20%, rgba(255,255,255,0.6) 1px, transparent 1px)',
              backgroundSize: '22px 22px',
            }}
          />
          <div className="relative">
            <h2 className="mx-auto max-w-2xl font-display text-3xl font-extrabold leading-tight text-white sm:text-4xl">
              Put your field sales on the pulse today
            </h2>
            <p className="mx-auto mt-4 max-w-xl text-lg text-white/90">
              Download Retail Pulse and give your team orders, routes and reports
              in one place — free to get started.
            </p>

            <div className="mt-9 flex flex-col items-center justify-center gap-4 sm:flex-row">
              <a
                href={PLAY_STORE_URL}
                className="group inline-flex items-center gap-3 rounded-2xl bg-ink px-6 py-4 text-left text-white transition-transform hover:-translate-y-0.5"
              >
                <Play className="h-7 w-7 fill-white" />
                <span className="leading-tight">
                  <span className="block text-[11px] uppercase tracking-wide text-white/70">
                    Get it on
                  </span>
                  <span className="block text-lg font-semibold">Google Play</span>
                </span>
              </a>
              <a
                href="mailto:support@vengurlatech.com?subject=RetailPulse%20enquiry"
                className="inline-flex items-center gap-2 rounded-2xl bg-white/15 px-6 py-4 text-base font-semibold text-white backdrop-blur-sm transition-colors hover:bg-white/25"
              >
                <Mail className="h-5 w-5" /> Talk to us
              </a>
            </div>
          </div>
        </div>
      </div>
    </section>
  )
}
