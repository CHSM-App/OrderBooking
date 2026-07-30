import React from 'react'
import { Mail, Phone, Globe } from 'lucide-react'
import logo from '../images/orderbooking.jpg'

const NAV = [
  { href: '#features', label: 'Features' },
  { href: '#how', label: 'How it works' },
  { href: '#roles', label: 'For your team' },
  { href: '#download', label: 'Download' },
]

export default function Footer() {
  return (
    <footer id="contact" className="border-t border-black/5 bg-white">
      <div className="container-x py-14">
        <div className="grid gap-10 sm:grid-cols-2 lg:grid-cols-[1.5fr_1fr_1fr]">
          {/* Brand */}
          <div>
            <a href="#top" className="flex items-center gap-2.5">
              <img
                src={logo}
                alt="RetailPulse logo"
                className="h-9 w-9 rounded-xl object-cover shadow-glow"
              />
              <span className="font-display text-lg font-extrabold tracking-tight text-ink">
                Retail <span className="text-brand-500">Pulse</span>
              </span>
            </a>
            <p className="mt-4 max-w-sm text-[15px] leading-relaxed text-ink-soft">
              Field sales and order-booking, built for distributors and their
              teams on the ground. A product by VengurlaTech.
            </p>
          </div>

          {/* Explore */}
          <div>
            <h4 className="font-display text-sm font-bold uppercase tracking-wider text-ink-muted">
              Explore
            </h4>
            <ul className="mt-4 space-y-3">
              {NAV.map((l) => (
                <li key={l.href}>
                  <a
                    href={l.href}
                    className="text-[15px] text-ink-soft transition-colors hover:text-brand-600"
                  >
                    {l.label}
                  </a>
                </li>
              ))}
            </ul>
          </div>

          {/* Contact */}
          <div>
            <h4 className="font-display text-sm font-bold uppercase tracking-wider text-ink-muted">
              Get in touch
            </h4>
            <div className="mt-4 flex flex-col gap-3">
              <a
                href="mailto:support@vengurlatech.com"
                className="inline-flex items-center gap-2 text-[15px] font-medium text-ink transition-colors hover:text-brand-600"
              >
                <Mail className="h-4 w-4 text-brand-500" />
                support@vengurlatech.com
              </a>
              <a
                href="tel:+919422229951"
                className="inline-flex items-center gap-2 text-[15px] font-medium text-ink transition-colors hover:text-brand-600"
              >
                <Phone className="h-4 w-4 text-brand-500" />
                +91 94222 29951
              </a>
              <a
                href="https://vengurlatech.com"
                target="_blank"
                rel="noopener noreferrer"
                className="inline-flex items-center gap-2 text-[15px] font-medium text-ink transition-colors hover:text-brand-600"
              >
                <Globe className="h-4 w-4 text-brand-500" />
                vengurlatech.com
              </a>
            </div>
          </div>
        </div>

        <div className="mt-12 flex flex-col items-center justify-between gap-3 border-t border-black/5 pt-6 sm:flex-row">
          <p className="text-sm text-ink-muted">
            ©{' '}
            {/* Subtle staff entry point to the superadmin panel. */}
            <a
              href="/superadmin_login.html"
              className="cursor-default text-inherit no-underline"
              aria-label="Staff access"
            >
              {new Date().getFullYear()}
            </a>{' '}
            VengurlaTech. All rights reserved.
          </p>
          <p className="text-sm text-ink-muted">
            Made for the field · Retail Pulse
          </p>
        </div>
      </div>
    </footer>
  )
}
