import React from 'react'
import { LogIn, MapPinned, LineChart } from 'lucide-react'

const STEPS = [
  {
    icon: LogIn,
    step: '01',
    title: 'Check in & start the day',
    body: 'Your rep opens the app, checks in, and Retail Pulse starts tracking the route and attendance automatically.',
  },
  {
    icon: MapPinned,
    step: '02',
    title: 'Visit shops, take orders',
    body: 'At each shop they log the visit and book the order — products, quantities and totals captured in seconds.',
  },
  {
    icon: LineChart,
    step: '03',
    title: 'See results in real time',
    body: 'Back at the office, orders, revenue and routes are already on your dashboard. No reconciling, no waiting.',
  },
]

export default function HowItWorks() {
  return (
    <section id="how" className="relative overflow-hidden bg-ink py-20 text-white sm:py-28">
      <div className="pointer-events-none absolute inset-0 opacity-[0.35]">
        <div className="absolute -left-20 top-10 h-80 w-80 rounded-full bg-brand-500/40 blur-[120px]" />
        <div className="absolute -right-10 bottom-0 h-72 w-72 rounded-full bg-brand-600/30 blur-[110px]" />
      </div>

      <div className="container-x relative">
        <div className="reveal mx-auto max-w-2xl text-center">
          <p className="text-sm font-bold uppercase tracking-widest text-brand-400">
            How it works
          </p>
          <h2 className="mt-3 font-display text-3xl font-extrabold tracking-tight sm:text-4xl">
            Three steps from field to dashboard
          </h2>
        </div>

        <div className="mt-14 grid gap-6 md:grid-cols-3">
          {STEPS.map((s, i) => (
            <div
              key={s.step}
              className="reveal relative rounded-2xl border border-white/10 bg-white/5 p-7 backdrop-blur-sm"
              style={{ transitionDelay: `${i * 90}ms` }}
            >
              <span className="font-mono text-sm font-semibold text-brand-400">
                {s.step}
              </span>
              <span className="mt-4 inline-flex h-12 w-12 items-center justify-center rounded-xl bg-brand-gradient text-white shadow-glow">
                <s.icon className="h-6 w-6" />
              </span>
              <h3 className="mt-4 font-display text-xl font-bold">{s.title}</h3>
              <p className="mt-2 leading-relaxed text-white/70">{s.body}</p>
            </div>
          ))}
        </div>
      </div>
    </section>
  )
}
