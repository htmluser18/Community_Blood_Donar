# Project Progress & Handoff Checkpoint

**Project:** Community Blood Donor Registry & Emergency Request System (PulseGrid)  
**Working Style Rules:**
- Break the build into pieces and complete/verify one by one.
- Keep code simple, clean, and efficient—no over-engineering.
- Production-ready only—never fake external services with temporary local mocks; always instruct the user clearly on what they need to set up (Supabase, Firebase, SMS, hosting, etc.).

---

## Locked-In Tech Stack
- **Frontend (Web / PWA):** React (Vite) + TypeScript + Tailwind CSS v4
- **Maps & Geolocation:** Leaflet.js + OpenStreetMap (Nominatim API)
- **Backend API:** Node.js + Express + TypeScript
- **Database & Auth:** PostgreSQL (Supabase) with PostGIS extension + Built-in Supabase Auth + RLS
- **File Storage:** Supabase Storage (`requisition-slips` private bucket)
- **Notifications (Piece 5):** Firebase Cloud Messaging (FCM) + Twilio / Fast2SMS

---

## Build Roadmap & Current Status

- [ ] **Piece 1 — App Scaffold & Supabase Foundation** *(In Progress — code ready, waiting on user `.env` + SQL execution)*
  - [x] Root `.gitignore` created
  - [x] `supabase/migrations/001_init_schema.sql` written (PostGIS, 6 tables: `profiles`, `donor_profiles`, `hospitals`, `blood_requests`, `request_alerts`, `donations`; NBTC cooldown + ABO/Rh functions; Privacy Shield RLS; `requisition-slips` bucket; Realtime enabled)
  - [x] `backend/` Express + TypeScript scaffolded, `npm install` completed, `npm run build` (`tsc`) verified
  - [x] `frontend/` React + Vite + Tailwind + PWA manifest scaffolded, `npm install` completed, `npm run build` verified
  - [ ] **Remaining in Piece 1:** User runs `001_init_schema.sql` in Supabase SQL Editor, creates `backend/.env` and `frontend/.env`, and AI verifies live `/health` endpoint against Supabase.
- [ ] **Piece 2 — Auth & Smart Donor Onboarding** (Signup/Login for Donor vs. Hospital/Requester, NBTC medical pre-screening, automatic 90/120-day & 14-day SDP cooldown lock, Available/Busy/Snooze toggle)
- [ ] **Piece 3 — Maps, Geocoding & Request Verification** (Leaflet + Nominatim, Hospital/Public request creation, `requisition-slips` upload + admin verification, duplicate request deduplication)
- [ ] **Piece 4 — Matching Engine, Expanding Rings & Cooldown Cron** (`ST_DWithin` concentric 2 km → 5 km → 10 km dispatch, ABO/Rh compatibility matrix, Whole Blood/SDP/Plasma rules, quota-capped auto-close, background cron)
- [ ] **Piece 5 — Real-Time Alerts (FCM + SMS) & Arrival Handoff** (FCM push with Accept/Decline, SMS fallback, Zero-Exposure Privacy Shield unlock, navigation route, Donation Verification Code handoff)
- [ ] **Piece 6 — Institutional Dashboard, Heatmap & Impact Ledger** (Hospital live ETA monitor, anonymized ward/PIN heatmap, donor credibility ledger & certificates)
- [ ] **Piece 7 — Production Deployment** (Deploy frontend & backend, verify live HTTPS, PWA, FCM, and Supabase end-to-end)

---

## Environment Notes
- **Node.js:** Installed at `C:\Program Files\nodejs\node.exe` (`v26.14.0`, `npm` `11.21.3`). *(Note: if terminal reports `node` not recognized, prepend `C:\Program Files\nodejs` to PATH or restart IDE.)*
- **Supabase Project:** Created by user; awaiting SQL migration + `.env` files.

---

## Where to Resume Next Session
Tell the assistant: **"Read `PROGRESS.md` and let's continue from Piece 1."**

**Your immediate checklist when you're back:**
1. Run `supabase/migrations/001_init_schema.sql` in **Supabase Dashboard → SQL Editor**.
2. Create `backend/.env` from `backend/.env.example` with your `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `SUPABASE_SERVICE_ROLE_KEY`.
3. Create `frontend/.env` from `frontend/.env.example` with your `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` (leave `VITE_API_URL=http://localhost:4000`).
4. Tell the assistant **"done"** so it tests `/health` against your live Supabase database and moves on to **Piece 2**.
