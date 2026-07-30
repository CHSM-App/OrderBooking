import React from 'react'
import { Download, MapPin, Star, ChevronRight } from 'lucide-react'
import PhoneMock from '../components/PhoneMock'

const PLAY_STORE_URL =
  'https://play.google.com/store/apps/details?id=com.vengurlatech.retail_pulse'

export default function Hero() {
  return (
    <section id="top" className="relative overflow-hidden pt-28 pb-20 sm:pt-36 sm:pb-28">
      {/* Atmospheric background */}
      <div className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute -right-32 -top-32 h-[520px] w-[520px] rounded-full bg-brand-200/50 blur-[120px]" />
        <div className="absolute -left-24 top-40 h-[420px] w-[420px] rounded-full bg-brand-100/70 blur-[110px]" />
        <div
          className="absolute inset-0 animate-grid-pan opacity-[0.5]"
          style={{
            backgroundImage:
              'linear-gradient(rgba(239,122,52,0.06) 1px, transparent 1px), linear-gradient(90deg, rgba(239,122,52,0.06) 1px, transparent 1px)',
            backgroundSize: '48px 48px',
            maskImage: 'radial-gradient(ellipse at 50% 30%, black 40%, transparent 75%)',
            WebkitMaskImage:
              'radial-gradient(ellipse at 50% 30%, black 40%, transparent 75%)',
          }}
        />
      </div>

      <div className="container-x grid items-center gap-14 lg:grid-cols-[1.05fr_0.95fr]">
        {/* Copy */}
        <div className="text-center lg:text-left">
          <span className="inline-flex animate-fade-up items-center gap-2 rounded-full border border-brand-200 bg-brand-50 px-4 py-1.5 text-xs font-semibold uppercase tracking-wider text-brand-700">
            <MapPin className="h-3.5 w-3.5" /> Field sales · Order booking
          </span>

          <h1
            className="mt-6 animate-fade-up font-display text-4xl font-extrabold leading-[1.05] tracking-tight text-ink sm:text-6xl"
            style={{ animationDelay: '80ms' }}
          >
            Run your field team
            <span className="block text-brand-500">on the pulse.</span>
          </h1>

          <p
            className="mx-auto mt-6 max-w-xl animate-fade-up text-lg leading-relaxed text-ink-soft lg:mx-0"
            style={{ animationDelay: '160ms' }}
          >
            Retail Pulse puts orders, shop visits, live routes and daily sales in
            one app — built for distributors and their sales officers on the
            ground. Take orders, track attendance, and see revenue the moment it
            happens.
          </p>

          <div
            className="mt-9 flex animate-fade-up flex-col items-center gap-4 sm:flex-row lg:items-start"
            style={{ animationDelay: '240ms' }}
          >
            <a
              href={PLAY_STORE_URL}
              target="_blank"
              rel="noopener noreferrer"
              className="group inline-flex items-center gap-3 rounded-2xl bg-brand-gradient px-6 py-4 text-base font-semibold text-white shadow-glow transition-transform hover:-translate-y-0.5"
            >
              <Download className="h-5 w-5" />
              Get it on Google Play
            </a>
            <a
              href="#features"
              className="inline-flex items-center gap-1.5 rounded-2xl border border-black/10 bg-white px-6 py-4 text-base font-semibold text-ink transition-colors hover:border-brand-300 hover:text-brand-600"
            >
              See features <ChevronRight className="h-4 w-4" />
            </a>
          </div>

          {/* Trust row */}
          <div
            className="mt-9 flex animate-fade-up items-center justify-center gap-6 lg:justify-start"
            style={{ animationDelay: '320ms' }}
          >
            <div className="flex items-center gap-1.5">
              {[...Array(5)].map((_, i) => (
                <Star key={i} className="h-4 w-4 fill-brand-500 text-brand-500" />
              ))}
              <span className="ml-1 text-sm font-medium text-ink-muted">
                Built for daily field use
              </span>
            </div>
          </div>
        </div>

        {/* Phone mock */}
        <div className="flex animate-fade-up justify-center lg:justify-end" style={{ animationDelay: '200ms' }}>
          <PhoneMock />
        </div>
      </div>
    </section>
  )
}
