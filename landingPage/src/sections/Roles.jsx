import React from 'react'
import { UserCheck, ShieldCheck, Briefcase, Check } from 'lucide-react'

const ROLES = [
  {
    icon: UserCheck,
    tag: 'SO',
    title: 'Sales Officer',
    points: [
      'Take orders shop-by-shop',
      'Auto check-in & route tracking',
      'See personal daily targets',
    ],
  },
  {
    icon: Briefcase,
    tag: 'ASM',
    title: 'Area Sales Manager',
    points: [
      'Monitor the whole team live',
      'Compare region & product sales',
      'Track field attendance',
    ],
    featured: true,
  },
  {
    icon: ShieldCheck,
    tag: 'Admin',
    title: 'Distributor / Admin',
    points: [
      'Manage products & employees',
      'Full revenue & order overview',
      'Export reports any time',
    ],
  },
]

export default function Roles() {
  return (
    <section id="roles" className="py-20 sm:py-28">
      <div className="container-x">
        <div className="reveal mx-auto max-w-2xl text-center">
          <p className="text-sm font-bold uppercase tracking-widest text-brand-600">
            For every role
          </p>
          <h2 className="mt-3 font-display text-3xl font-extrabold tracking-tight text-ink sm:text-4xl">
            One app, tuned to how your team works
          </h2>
        </div>

        <div className="mt-14 grid gap-6 md:grid-cols-3">
          {ROLES.map((r, i) => (
            <div
              key={r.tag}
              className={`reveal rounded-2xl border p-7 transition-all hover:-translate-y-1 ${
                r.featured
                  ? 'border-transparent bg-brand-gradient text-white shadow-glow'
                  : 'border-black/5 bg-white text-ink shadow-card hover:shadow-card-lg'
              }`}
              style={{ transitionDelay: `${i * 80}ms` }}
            >
              <div className="flex items-center justify-between">
                <span
                  className={`inline-flex h-11 w-11 items-center justify-center rounded-xl ${
                    r.featured ? 'bg-white/20 text-white' : 'bg-brand-50 text-brand-600'
                  }`}
                >
                  <r.icon className="h-6 w-6" />
                </span>
                <span
                  className={`rounded-md px-2.5 py-1 text-xs font-bold ${
                    r.featured ? 'bg-white/20 text-white' : 'bg-brand-100 text-brand-700'
                  }`}
                >
                  {r.tag}
                </span>
              </div>
              <h3 className="mt-5 font-display text-xl font-bold">{r.title}</h3>
              <ul className="mt-4 space-y-2.5">
                {r.points.map((p) => (
                  <li key={p} className="flex items-start gap-2.5 text-[15px]">
                    <Check
                      className={`mt-0.5 h-4 w-4 flex-shrink-0 ${
                        r.featured ? 'text-white' : 'text-brand-500'
                      }`}
                      strokeWidth={3}
                    />
                    <span className={r.featured ? 'text-white/90' : 'text-ink-soft'}>
                      {p}
                    </span>
                  </li>
                ))}
              </ul>
            </div>
          ))}
        </div>
      </div>
    </section>
  )
}
