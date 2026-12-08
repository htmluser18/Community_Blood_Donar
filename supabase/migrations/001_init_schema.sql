-- 001_init_schema.sql
-- Community Blood Donor Registry & Emergency Request System
-- Run this in Supabase Dashboard -> SQL Editor

-- 1. Enable PostGIS for geospatial radius matching
CREATE EXTENSION IF NOT EXISTS postgis;

-- 2. Profiles (1:1 with Supabase auth.users)
CREATE TABLE IF NOT EXISTS public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  role TEXT NOT NULL DEFAULT 'donor' CHECK (role IN ('donor', 'hospital', 'requester', 'admin')),
  full_name TEXT NOT NULL,
  phone TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Auto-create profile row on signup from auth metadata (blocks self-assigning 'admin')
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  requested_role TEXT;
BEGIN
  requested_role := COALESCE(NEW.raw_user_meta_data->>'role', 'donor');
  IF requested_role NOT IN ('donor', 'hospital', 'requester') THEN
    requested_role := 'donor';
  END IF;

  INSERT INTO public.profiles (id, role, full_name, phone)
  VALUES (
    NEW.id,
    requested_role,
    COALESCE(NEW.raw_user_meta_data->>'full_name', 'User'),
    NEW.raw_user_meta_data->>'phone'
  )
  ON CONFLICT (id) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- 3. Donor Profiles (Pre-screening, Cooldown, Availability & PostGIS Location)
CREATE TABLE IF NOT EXISTS public.donor_profiles (
  user_id UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  blood_group TEXT NOT NULL CHECK (blood_group IN ('A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-')),
  age INT NOT NULL CHECK (age BETWEEN 18 AND 65),
  weight_kg NUMERIC(5,2) NOT NULL CHECK (weight_kg >= 45),
  sex TEXT NOT NULL CHECK (sex IN ('male', 'female', 'other')),
  health_cleared BOOLEAN NOT NULL DEFAULT false,
  health_declarations JSONB NOT NULL DEFAULT '{}'::jsonb,
  availability_status TEXT NOT NULL DEFAULT 'available' CHECK (availability_status IN ('available', 'busy', 'snooze')),
  last_whole_blood_date DATE,
  last_sdp_date DATE,
  last_plasma_date DATE,
  location GEOGRAPHY(Point, 4326),
  ward_or_pincode TEXT,
  fcm_token TEXT,
  verified_donations_count INT NOT NULL DEFAULT 0,
  response_score NUMERIC(5,2) NOT NULL DEFAULT 100.00,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_donor_location
  ON public.donor_profiles USING GIST (location);

CREATE INDEX IF NOT EXISTS idx_donor_blood_availability
  ON public.donor_profiles (blood_group, availability_status, health_cleared);

-- 4. Hospitals & Blood Banks
CREATE TABLE IF NOT EXISTS public.hospitals (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  admin_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  name TEXT NOT NULL,
  address TEXT NOT NULL,
  blood_bank_wing TEXT,
  location GEOGRAPHY(Point, 4326) NOT NULL,
  ward_or_pincode TEXT,
  is_verified BOOLEAN NOT NULL DEFAULT false,
  contact_phone TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_hospital_location
  ON public.hospitals USING GIST (location);

-- 5. Blood Requests
CREATE TABLE IF NOT EXISTS public.blood_requests (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  created_by UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  hospital_id UUID REFERENCES public.hospitals(id) ON DELETE SET NULL,
  hospital_name TEXT NOT NULL,
  hospital_location GEOGRAPHY(Point, 4326) NOT NULL,
  patient_ref_hash TEXT,
  patient_ward_bed TEXT,
  blood_group TEXT NOT NULL CHECK (blood_group IN ('A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-')),
  component TEXT NOT NULL DEFAULT 'whole_blood' CHECK (component IN ('whole_blood', 'sdp', 'plasma')),
  match_mode TEXT NOT NULL DEFAULT 'compatible' CHECK (match_mode IN ('exact', 'compatible')),
  urgency TEXT NOT NULL DEFAULT 'urgent' CHECK (urgency IN ('critical', 'urgent', 'planned')),
  units_needed INT NOT NULL CHECK (units_needed > 0 AND units_needed <= 20),
  units_pledged INT NOT NULL DEFAULT 0,
  units_completed INT NOT NULL DEFAULT 0,
  requisition_slip_path TEXT,
  verification_channel TEXT NOT NULL CHECK (verification_channel IN ('hospital_admin', 'requisition_slip')),
  is_verified BOOLEAN NOT NULL DEFAULT false,
  current_radius_km INT NOT NULL DEFAULT 2 CHECK (current_radius_km IN (2, 5, 10)),
  last_expanded_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  status TEXT NOT NULL DEFAULT 'pending_verification' CHECK (
    status IN ('pending_verification', 'active', 'quota_met', 'cancelled', 'expired')
  ),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_requests_status_radius
  ON public.blood_requests (status, is_verified, current_radius_km);

CREATE INDEX IF NOT EXISTS idx_requests_dedup
  ON public.blood_requests (patient_ref_hash, status)
  WHERE patient_ref_hash IS NOT NULL;

-- 6. Request Alerts (Dispatched to specific matched donors)
CREATE TABLE IF NOT EXISTS public.request_alerts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id UUID NOT NULL REFERENCES public.blood_requests(id) ON DELETE CASCADE,
  donor_id UUID NOT NULL REFERENCES public.donor_profiles(user_id) ON DELETE CASCADE,
  radius_km INT NOT NULL,
  distance_km NUMERIC(6,2) NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (
    status IN ('pending', 'accepted', 'declined', 'cancelled_quota_met', 'expired')
  ),
  verification_code TEXT,
  eta_minutes INT,
  responded_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (request_id, donor_id)
);

CREATE INDEX IF NOT EXISTS idx_alerts_donor_status
  ON public.request_alerts (donor_id, status);

CREATE INDEX IF NOT EXISTS idx_alerts_request_status
  ON public.request_alerts (request_id, status);

-- 7. Completed Donations Ledger
CREATE TABLE IF NOT EXISTS public.donations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id UUID NOT NULL REFERENCES public.blood_requests(id) ON DELETE CASCADE,
  alert_id UUID UNIQUE REFERENCES public.request_alerts(id) ON DELETE SET NULL,
  donor_id UUID NOT NULL REFERENCES public.donor_profiles(user_id) ON DELETE CASCADE,
  hospital_id UUID REFERENCES public.hospitals(id) ON DELETE SET NULL,
  component TEXT NOT NULL CHECK (component IN ('whole_blood', 'sdp', 'plasma')),
  blood_group TEXT NOT NULL CHECK (blood_group IN ('A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-')),
  verified_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  donated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================================================
-- HELPER FUNCTIONS: NBTC Eligibility, ABO/Rh Matrix & Anonymized Summaries
-- ============================================================================

CREATE OR REPLACE FUNCTION public.is_donor_eligible_for_component(
  p_donor public.donor_profiles,
  p_component TEXT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
  wb_cooldown_days INT;
BEGIN
  IF p_donor.health_cleared IS NOT TRUE THEN
    RETURN FALSE;
  END IF;

  IF p_donor.availability_status <> 'available' THEN
    RETURN FALSE;
  END IF;

  IF p_donor.age < 18 OR p_donor.age > 65 THEN
    RETURN FALSE;
  END IF;

  wb_cooldown_days := CASE WHEN p_donor.sex = 'male' THEN 90 ELSE 120 END;

  IF p_component = 'whole_blood' THEN
    IF p_donor.weight_kg < 45 THEN
      RETURN FALSE;
    END IF;
    RETURN (
      p_donor.last_whole_blood_date IS NULL
      OR CURRENT_DATE >= (p_donor.last_whole_blood_date + wb_cooldown_days)
    );
  ELSIF p_component = 'sdp' THEN
    -- Standard SDP weight threshold is 50 kg
    IF p_donor.weight_kg < 50 THEN
      RETURN FALSE;
    END IF;
    RETURN (
      (p_donor.last_sdp_date IS NULL OR CURRENT_DATE >= (p_donor.last_sdp_date + 14))
      AND (p_donor.last_whole_blood_date IS NULL OR CURRENT_DATE >= (p_donor.last_whole_blood_date + 28))
    );
  ELSIF p_component = 'plasma' THEN
    IF p_donor.weight_kg < 50 THEN
      RETURN FALSE;
    END IF;
    RETURN (
      (p_donor.last_plasma_date IS NULL OR CURRENT_DATE >= (p_donor.last_plasma_date + 14))
      AND (p_donor.last_whole_blood_date IS NULL OR CURRENT_DATE >= (p_donor.last_whole_blood_date + 28))
    );
  END IF;

  RETURN FALSE;
END;
$$;

-- Returns compatible donor blood groups for a recipient blood group (RBC / Whole Blood rules)
CREATE OR REPLACE FUNCTION public.compatible_donor_groups(
  p_recipient_group TEXT,
  p_match_mode TEXT DEFAULT 'compatible'
)
RETURNS TEXT[]
LANGUAGE plpgsql
IMMUTABLE
AS $$
BEGIN
  IF p_match_mode = 'exact' THEN
    RETURN ARRAY[p_recipient_group];
  END IF;

  RETURN CASE p_recipient_group
    WHEN 'O-'  THEN ARRAY['O-']
    WHEN 'O+'  THEN ARRAY['O+', 'O-']
    WHEN 'A-'  THEN ARRAY['A-', 'O-']
    WHEN 'A+'  THEN ARRAY['A+', 'A-', 'O+', 'O-']
    WHEN 'B-'  THEN ARRAY['B-', 'O-']
    WHEN 'B+'  THEN ARRAY['B+', 'B-', 'O+', 'O-']
    WHEN 'AB-' THEN ARRAY['AB-', 'A-', 'B-', 'O-']
    WHEN 'AB+' THEN ARRAY['AB+', 'AB-', 'A+', 'A-', 'B+', 'B-', 'O+', 'O-']
    ELSE ARRAY[p_recipient_group]
  END;
END;
$$;

-- Zero-Exposure Privacy Shield: returns ONLY anonymized counts within radius, never donor PII
CREATE OR REPLACE FUNCTION public.get_nearby_donor_summary(
  p_lat DOUBLE PRECISION,
  p_lng DOUBLE PRECISION,
  p_blood_group TEXT,
  p_component TEXT DEFAULT 'whole_blood',
  p_match_mode TEXT DEFAULT 'compatible',
  p_radius_km INT DEFAULT 5
)
RETURNS TABLE (
  eligible_count BIGINT,
  closest_distance_km NUMERIC
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  WITH target AS (
    SELECT ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography AS pt
  )
  SELECT
    COUNT(*) AS eligible_count,
    ROUND((MIN(ST_Distance(d.location, target.pt)) / 1000.0)::numeric, 1) AS closest_distance_km
  FROM public.donor_profiles d
  CROSS JOIN target
  WHERE d.location IS NOT NULL
    AND d.blood_group = ANY(public.compatible_donor_groups(p_blood_group, p_match_mode))
    AND public.is_donor_eligible_for_component(d, p_component)
    AND ST_DWithin(d.location, target.pt, p_radius_km * 1000.0);
$$;

-- Anonymized Ward / PIN Code Heatmap for Institutional & Volunteer Dashboard
CREATE OR REPLACE FUNCTION public.get_ward_donor_heatmap()
RETURNS TABLE (
  ward_or_pincode TEXT,
  blood_group TEXT,
  total_donors BIGINT,
  available_donors BIGINT,
  center_lat DOUBLE PRECISION,
  center_lng DOUBLE PRECISION
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    COALESCE(ward_or_pincode, 'Unspecified') AS ward_or_pincode,
    blood_group,
    COUNT(*) AS total_donors,
    COUNT(*) FILTER (WHERE availability_status = 'available' AND health_cleared) AS available_donors,
    AVG(ST_Y(location::geometry)) AS center_lat,
    AVG(ST_X(location::geometry)) AS center_lng
  FROM public.donor_profiles
  WHERE location IS NOT NULL
  GROUP BY COALESCE(ward_or_pincode, 'Unspecified'), blood_group;
$$;

-- ============================================================================
-- ROW LEVEL SECURITY (ZERO-EXPOSURE PRIVACY SHIELD)
-- ============================================================================

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.donor_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hospitals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.blood_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.request_alerts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.donations ENABLE ROW LEVEL SECURITY;

-- Profiles: own profile OR donor who explicitly accepted requester's request
CREATE POLICY "Users read own profile"
  ON public.profiles FOR SELECT
  USING (auth.uid() = id);

CREATE POLICY "Requesters read accepted donor contact"
  ON public.profiles FOR SELECT
  USING (
    EXISTS (
      SELECT 1
      FROM public.request_alerts ra
      JOIN public.blood_requests br ON br.id = ra.request_id
      WHERE ra.donor_id = profiles.id
        AND ra.status = 'accepted'
        AND br.created_by = auth.uid()
    )
  );

CREATE POLICY "Users update own profile"
  ON public.profiles FOR UPDATE
  USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id);

-- Donor profiles: strictly self-read/write only (no public browsing of donor PII)
CREATE POLICY "Donors read own donor_profile"
  ON public.donor_profiles FOR SELECT
  USING (auth.uid() = user_id);

CREATE POLICY "Donors insert own donor_profile"
  ON public.donor_profiles FOR INSERT
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Donors update own donor_profile"
  ON public.donor_profiles FOR UPDATE
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- Hospitals: verified hospitals readable by authenticated users; admins manage own
CREATE POLICY "Authenticated users read verified hospitals"
  ON public.hospitals FOR SELECT
  TO authenticated
  USING (is_verified = true OR admin_user_id = auth.uid());

CREATE POLICY "Hospital admins insert own hospital"
  ON public.hospitals FOR INSERT
  TO authenticated
  WITH CHECK (admin_user_id = auth.uid());

CREATE POLICY "Hospital admins update own hospital"
  ON public.hospitals FOR UPDATE
  TO authenticated
  USING (admin_user_id = auth.uid())
  WITH CHECK (admin_user_id = auth.uid());

-- Blood requests: creator reads own; active verified requests readable by alerted donors
CREATE POLICY "Creators read own requests"
  ON public.blood_requests FOR SELECT
  USING (created_by = auth.uid());

CREATE POLICY "Alerted donors read request details"
  ON public.blood_requests FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM public.request_alerts ra
      WHERE ra.request_id = blood_requests.id
        AND ra.donor_id = auth.uid()
    )
  );

CREATE POLICY "Authenticated users create requests"
  ON public.blood_requests FOR INSERT
  TO authenticated
  WITH CHECK (created_by = auth.uid());

-- Request alerts: donors read/respond to own alerts; requesters see anonymized/accepted status
CREATE POLICY "Donors read own alerts"
  ON public.request_alerts FOR SELECT
  USING (donor_id = auth.uid());

CREATE POLICY "Requesters read alerts for own requests"
  ON public.request_alerts FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM public.blood_requests br
      WHERE br.id = request_alerts.request_id
        AND br.created_by = auth.uid()
    )
  );

CREATE POLICY "Donors update own alerts"
  ON public.request_alerts FOR UPDATE
  USING (donor_id = auth.uid())
  WITH CHECK (donor_id = auth.uid());

-- Donations: donors read own donation history; creators read donations for their requests
CREATE POLICY "Donors read own donations"
  ON public.donations FOR SELECT
  USING (donor_id = auth.uid());

CREATE POLICY "Requesters read donations for own requests"
  ON public.donations FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM public.blood_requests br
      WHERE br.id = donations.request_id
        AND br.created_by = auth.uid()
    )
  );

-- ============================================================================
-- STORAGE BUCKET FOR REQUISITION SLIPS (PRIVATE)
-- ============================================================================
INSERT INTO storage.buckets (id, name, public)
VALUES ('requisition-slips', 'requisition-slips', false)
ON CONFLICT (id) DO NOTHING;

CREATE POLICY "Authenticated users upload own requisition slips"
  ON storage.objects FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'requisition-slips'
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

CREATE POLICY "Users read own requisition slips"
  ON storage.objects FOR SELECT
  TO authenticated
  USING (
    bucket_id = 'requisition-slips'
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

-- Enable Realtime on blood_requests and request_alerts for live quota/ETA updates
ALTER PUBLICATION supabase_realtime ADD TABLE public.blood_requests;
ALTER PUBLICATION supabase_realtime ADD TABLE public.request_alerts;
