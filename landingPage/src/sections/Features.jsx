import React from 'react'
import {
  ClipboardList,
  Route,
  CalendarCheck,
  BarChart3,
  Store,
  Wallet,
} from 'lucide-react'

const FEATURES = [
  {
    icon: ClipboardList,
    title: 'Order booking on the spot',
    body: 'Sales officers take orders shop-by-shop with live product catalogs and instant totals — no paper, no double entry.',
  },
  {
    icon: Route,
    title: 'Live GPS routes',
    body: 'See every rep’s route on the map with check-in / check-out times and total distance travelled for the day.',
  },
  {
    icon: CalendarCheck,
    title: 'Attendance & visits',
    body: 'Automatic attendance from field check-ins, plus a full log of every shop visited and the orders placed there.',
  },
  {
    icon: BarChart3,
    title: 'Sales reports that drill down',
    body: 'Product, region and employee reports across Today, This Month or any custom range — exportable in a tap.',
  },
  {
    icon: Store,
    title: 'Shop & order history',
    body: 'Track pending vs delivered orders per shop, with item counts and values kept in one searchable timeline.',
  },
  {
    icon: Wallet,
    title: 'Revenue at a glance',
    body: 'Orders taken, delivered revenue and total order value roll up to a live daily overview for SO and ASM roles.',
  },
]

export default function Features() {
  return (
    <section
      id="features"
      className="border-y border-brand-100 bg-gradient-to-b from-brand-50/60 to-transparent py-20 sm:py-28"
    >
      <div className="container-x">
        <div className="reveal mx-auto max-w-2xl text-center">
          <p className="text-sm font-bold uppercase tracking-widest text-brand-600">
            Everything the field needs
          </p>
          <h2 className="mt-3 font-display text-3xl font-extrabold tracking-tight text-ink sm:text-4xl">
            One app from the first order to the day’s report
          </h2>
          <p className="mt-4 text-lg text-ink-soft">
            Retail Pulse replaces the notebook, the spreadsheet and the end-of-day
            phone call with a single tool your team actually enjoys using.
          </p>
        </div>

        <div className="mt-14 grid gap-5 sm:grid-cols-2 lg:grid-cols-3">
          {FEATURES.map((f, i) => (
            <article
              key={f.title}
              className="reveal group relative overflow-hidden rounded-2xl border border-black/5 bg-white p-6 shadow-card transition-all hover:-translate-y-1 hover:border-brand-200 hover:shadow-card-lg"
              style={{ transitionDelay: `${(i % 3) * 60}ms` }}
            >
              <span className="absolute inset-x-0 top-0 h-1 origin-left scale-x-0 bg-brand-gradient transition-transform duration-300 group-hover:scale-x-100" />
              <span className="mb-4 inline-flex h-12 w-12 items-center justify-center rounded-xl bg-brand-50 text-brand-600 transition-colors group-hover:bg-brand-gradient group-hover:text-white">
                <f.icon className="h-6 w-6" strokeWidth={2} />
              </span>
              <h3 className="font-display text-lg font-bold text-ink">{f.title}</h3>
              <p className="mt-2 text-[15px] leading-relaxed text-ink-soft">{f.body}</p>
            </article>
          ))}
        </div>
      </div>
    </section>
  )
}
