import React from 'react'
import {
  Home,
  Package,
  ShoppingCart,
  Users,
  User,
  ClipboardList,
  CheckCircle2,
  Wallet,
  Plus,
  BarChart3,
} from 'lucide-react'

// A CSS recreation of the RetailPulse home screen — mirrors the real app UI so
// the landing hero shows the actual product, not a stock mockup.
export default function PhoneMock() {
  return (
    <div className="relative">
      {/* floating accent badges */}
      <div className="absolute -left-6 top-24 z-20 hidden animate-float rounded-2xl bg-white px-4 py-3 shadow-card-lg sm:block">
        <p className="text-[10px] font-semibold uppercase tracking-wider text-ink-muted">
          Today
        </p>
        <p className="font-display text-lg font-bold text-brand-600">₹1,750</p>
      </div>
      <div
        className="absolute -right-4 bottom-28 z-20 hidden animate-float rounded-2xl bg-white px-4 py-3 shadow-card-lg sm:block"
        style={{ animationDelay: '1.5s' }}
      >
        <p className="text-[10px] font-semibold uppercase tracking-wider text-ink-muted">
          Route
        </p>
        <p className="font-display text-sm font-bold text-ink">0.05 km · 1 shop</p>
      </div>

      {/* phone frame */}
      <div className="relative z-10 w-[280px] rounded-[2.6rem] border-[10px] border-ink bg-ink p-0 shadow-card-lg sm:w-[300px]">
        <div className="relative overflow-hidden rounded-[2rem] bg-[#f3f5f8]">
          {/* notch */}
          <div className="absolute left-1/2 top-2 z-20 h-5 w-24 -translate-x-1/2 rounded-full bg-ink" />

          {/* orange header */}
          <div className="bg-brand-gradient px-4 pb-3 pt-9">
            <div className="flex items-center gap-2 text-white">
              <span className="grid h-8 w-8 place-items-center rounded-full bg-white/25 text-sm font-bold">
                J
              </span>
              <span className="text-sm font-semibold">Hi, john doe</span>
            </div>
          </div>

          {/* greeting card */}
          <div className="px-3">
            <div className="-mt-1 rounded-2xl bg-brand-gradient p-4 text-white shadow-glow">
              <p className="text-[11px] opacity-90">Good Afternoon, Admin</p>
              <p className="font-display text-lg font-bold leading-tight">john doe</p>
              <p className="mt-1 text-[11px] opacity-90">Cold Drink Distributor</p>
            </div>
          </div>

          {/* overview */}
          <div className="px-3 pb-4 pt-4">
            <div className="mb-2 flex items-center justify-between">
              <p className="text-xs font-bold text-ink">Today's Overview</p>
              <div className="flex gap-1 text-[10px] font-semibold">
                <span className="rounded-md bg-brand-500 px-2 py-0.5 text-white">SO</span>
                <span className="rounded-md bg-black/5 px-2 py-0.5 text-ink-muted">
                  ASM
                </span>
              </div>
            </div>

            <div className="mb-2 flex items-center justify-between rounded-xl bg-white p-3 shadow-card">
              <div className="flex items-center gap-2">
                <ClipboardList className="h-4 w-4 text-brand-500" />
                <div>
                  <p className="font-display text-base font-bold leading-none text-ink">
                    0
                  </p>
                  <p className="text-[9px] text-ink-muted">SO Orders Taken</p>
                </div>
              </div>
              <div className="text-right">
                <p className="font-display text-base font-bold leading-none text-brand-600">
                  ₹0
                </p>
                <p className="text-[9px] text-ink-muted">Total Order Value</p>
              </div>
            </div>

            <div className="mb-2 grid grid-cols-3 gap-2">
              <MiniStat icon={CheckCircle2} value="0" label="Delivered" />
              <MiniStat icon={Wallet} value="₹0" label="Del. Revenue" />
              <MiniStat icon={Users} value="0" label="SO Active" />
            </div>

            <div className="mb-3 flex items-center gap-2 rounded-xl bg-white p-3 shadow-card">
              <Package className="h-4 w-4 text-brand-500" />
              <p className="font-display text-base font-bold text-ink">0</p>
              <p className="text-[10px] text-ink-muted">Total Products</p>
            </div>

            {/* quick actions */}
            <p className="mb-2 text-xs font-bold text-ink">Quick Actions</p>
            <div className="grid grid-cols-2 gap-2">
              <div className="flex flex-col items-center gap-1 rounded-xl bg-brand-100 p-3">
                <Plus className="h-4 w-4 text-brand-600" />
                <span className="text-[10px] font-semibold text-brand-700">
                  Add Product
                </span>
              </div>
              <div className="flex flex-col items-center gap-1 rounded-xl bg-emerald-50 p-3">
                <BarChart3 className="h-4 w-4 text-emerald-600" />
                <span className="text-[10px] font-semibold text-emerald-700">
                  Reports
                </span>
              </div>
            </div>
          </div>

          {/* bottom nav */}
          <div className="flex items-center justify-around border-t border-black/5 bg-white px-4 py-3">
            <Home className="h-5 w-5 text-brand-500" />
            <Package className="h-5 w-5 text-ink-muted" />
            <span className="grid h-9 w-9 -translate-y-1 place-items-center rounded-full bg-brand-100">
              <ShoppingCart className="h-5 w-5 text-brand-600" />
            </span>
            <Users className="h-5 w-5 text-ink-muted" />
            <User className="h-5 w-5 text-ink-muted" />
          </div>
        </div>
      </div>
    </div>
  )
}

function MiniStat({ icon: Icon, value, label }) {
  return (
    <div className="rounded-xl bg-white p-2.5 shadow-card">
      <Icon className="mb-1 h-3.5 w-3.5 text-brand-500" />
      <p className="font-display text-sm font-bold leading-none text-ink">{value}</p>
      <p className="mt-0.5 text-[8px] text-ink-muted">{label}</p>
    </div>
  )
}
