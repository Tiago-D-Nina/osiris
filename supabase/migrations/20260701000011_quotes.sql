-- ============================================================================
-- Migration: 20260701000011_quotes.sql
-- FASE 1 — Agente SDR + Orçamento (HITL)
-- Épico F1-E2 (Orçamento HITL + dissolução do singleton app_settings)
-- Spec: ZERNIO_BUILD_PLAN.md §4.2 (Orçamento) e §4.8 (migração single→multi-tenant)
--
-- O que faz (net-new, org-scoped — NÃO é o singleton do SDR):
--   (1) quotes / quote_items / quote_approvals  (+org_id + RLS 4-policy)
--       - status CHECK inclui 'paid' (o trigger de Kanban 000012 mapeia paid→won)
--       - conversation_id → public.whatsapp_conversations(id); contact_id → public.contacts(id)
--       - quote_number é UNIQUE POR ORG (não global)
--   (2) org_commercial_settings  — dissolve o singleton public.app_settings(id=1) do SDR.
--       Config comercial + contador de numeração PER-ORG (quote_seq/quote_seq_year).
--       (ai_engine/ai_model NÃO entram aqui → vão para whatsapp_ai_config.model — R8)
--   (3) next_quote_number(p_org_id, prefix) — numeração atômica por org (sem sequence global)
--   (4) tg_assign_quote_number — reescrito p/ usar next_quote_number(NEW.org_id) (nada de app_settings id=1)
--   (5) consume_stock_atomic(p_quote_id) — baixa de estoque por orçamento, validando org
--   (6) FK stock_movements.related_quote_id → quotes(id)  (a tabela nasceu em 000010_catalog sem esta FK)
--
-- Base verificada em flowcrm-remix-20-04/.lovable/consolidated_schema.sql:
--   public.contacts(id), public.whatsapp_conversations(id), public.organizations(id)
--   helpers: public.user_belongs_to_org(uuid,uuid), public.has_role(uuid,uuid,app_role)
--   public.update_updated_at_column()  (trigger de updated_at do base)
-- Fonte de DDL: remix-of-nina-or-amenteira/supabase/migrations/20260521000001_quote_pivot_schema.sql
-- Depende de: 20260701000010_catalog.sql (cria public.stock_movements com related_quote_id)
-- ============================================================================

-- ----------------------------------------------------------------------------
-- (2) org_commercial_settings — dissolve o singleton app_settings(id=1)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.org_commercial_settings (
  org_id                 uuid PRIMARY KEY REFERENCES public.organizations(id) ON DELETE CASCADE,
  company_name           text,
  company_doc            text,
  company_address        text,
  company_logo_url       text,
  company_phone          text,
  company_email          text,
  company_website        text,
  hitl_mode              text NOT NULL DEFAULT 'supervised' CHECK (hitl_mode IN ('auto','supervised')),
  default_validity_days  integer NOT NULL DEFAULT 7,
  default_discount_pct   numeric NOT NULL DEFAULT 0,
  default_freight        numeric NOT NULL DEFAULT 0,
  default_tax_pct        numeric NOT NULL DEFAULT 0,
  quote_number_prefix    text NOT NULL DEFAULT 'ORC',
  quote_observations_default text,
  whatsapp_send_caption  text NOT NULL DEFAULT 'Segue seu orçamento em PDF. Qualquer dúvida me chama!',
  pix_key                text,
  pix_holder             text,
  pix_bank               text,
  pix_instructions       text,
  payment_required       boolean NOT NULL DEFAULT false,
  llm_monthly_cap_usd    numeric(12,2),                              -- cap de custo LLM (semente billing)
  quote_seq              bigint NOT NULL DEFAULT 0,                  -- contador per-org (substitui a sequence GLOBAL do SDR)
  quote_seq_year         integer NOT NULL DEFAULT extract(year from now())::int,
  updated_at             timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.org_commercial_settings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "ocs_select" ON public.org_commercial_settings;
CREATE POLICY "ocs_select" ON public.org_commercial_settings
  FOR SELECT TO authenticated
  USING (public.user_belongs_to_org(auth.uid(), org_id));

DROP POLICY IF EXISTS "ocs_write" ON public.org_commercial_settings;
CREATE POLICY "ocs_write" ON public.org_commercial_settings
  FOR ALL TO authenticated
  USING (public.has_role(auth.uid(), org_id, 'owner') OR public.has_role(auth.uid(), org_id, 'admin'))
  WITH CHECK (public.has_role(auth.uid(), org_id, 'owner') OR public.has_role(auth.uid(), org_id, 'admin'));

DROP TRIGGER IF EXISTS update_org_commercial_settings_updated_at ON public.org_commercial_settings;
CREATE TRIGGER update_org_commercial_settings_updated_at
  BEFORE UPDATE ON public.org_commercial_settings
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

-- ----------------------------------------------------------------------------
-- (3) next_quote_number — numeração atômica POR ORG (sem sequence global)
--     Garante a existência da linha de settings antes do UPDATE...RETURNING.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.next_quote_number(p_org_id uuid, prefix text DEFAULT NULL)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_n      bigint;
  v_prefix text;
  v_year   integer := extract(year from now())::int;
BEGIN
  INSERT INTO public.org_commercial_settings (org_id)
    VALUES (p_org_id)
    ON CONFLICT (org_id) DO NOTHING;

  UPDATE public.org_commercial_settings
    SET quote_seq      = CASE WHEN quote_seq_year = v_year THEN quote_seq + 1 ELSE 1 END,
        quote_seq_year = v_year
    WHERE org_id = p_org_id
    RETURNING quote_seq, coalesce(prefix, quote_number_prefix, 'ORC')
    INTO v_n, v_prefix;

  RETURN format('%s-%s-%s', v_prefix, v_year::text, lpad(v_n::text, 5, '0'));
END;
$$;

-- ----------------------------------------------------------------------------
-- (1) quotes
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.quotes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  quote_number text,
  conversation_id uuid REFERENCES public.whatsapp_conversations(id) ON DELETE SET NULL,
  contact_id uuid REFERENCES public.contacts(id) ON DELETE SET NULL,

  status text NOT NULL DEFAULT 'draft'
    CHECK (status IN ('draft','pending_approval','approved','rejected','sent','expired','cancelled','paid')),

  -- valores monetários
  subtotal numeric NOT NULL DEFAULT 0,
  discount numeric NOT NULL DEFAULT 0,
  discount_pct numeric NOT NULL DEFAULT 0,
  tax numeric NOT NULL DEFAULT 0,
  freight numeric NOT NULL DEFAULT 0,
  total numeric NOT NULL DEFAULT 0,
  currency text NOT NULL DEFAULT 'BRL',

  -- validade
  validity_days integer NOT NULL DEFAULT 7,
  expires_at timestamptz,

  observations text,

  -- snapshot do cliente
  customer_name text,
  customer_doc text,
  customer_phone text,
  customer_email text,
  customer_address text,

  -- PDF
  pdf_url text,
  pdf_storage_path text,
  pdf_generated_at timestamptz,

  -- workflow HITL
  approval_required boolean NOT NULL DEFAULT true,
  approved_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  approved_at timestamptz,
  rejected_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  rejected_at timestamptz,
  rejection_reason text,
  sent_at timestamptz,
  sent_message_id uuid,

  created_by_agent boolean NOT NULL DEFAULT true,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT quotes_org_number_unique UNIQUE (org_id, quote_number)
);

CREATE INDEX IF NOT EXISTS idx_quotes_org_status ON public.quotes (org_id, status);
CREATE INDEX IF NOT EXISTS idx_quotes_conversation ON public.quotes (conversation_id);
CREATE INDEX IF NOT EXISTS idx_quotes_contact ON public.quotes (contact_id);
CREATE INDEX IF NOT EXISTS idx_quotes_created_at ON public.quotes (created_at DESC);

ALTER TABLE public.quotes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "quotes_select" ON public.quotes;
CREATE POLICY "quotes_select" ON public.quotes
  FOR SELECT TO authenticated USING (public.user_belongs_to_org(auth.uid(), org_id));

DROP POLICY IF EXISTS "quotes_insert" ON public.quotes;
CREATE POLICY "quotes_insert" ON public.quotes
  FOR INSERT TO authenticated WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));

DROP POLICY IF EXISTS "quotes_update" ON public.quotes;
CREATE POLICY "quotes_update" ON public.quotes
  FOR UPDATE TO authenticated
  USING (public.user_belongs_to_org(auth.uid(), org_id))
  WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));

DROP POLICY IF EXISTS "quotes_delete" ON public.quotes;
CREATE POLICY "quotes_delete" ON public.quotes
  FOR DELETE TO authenticated
  USING (public.has_role(auth.uid(), org_id, 'owner') OR public.has_role(auth.uid(), org_id, 'admin'));

-- ----------------------------------------------------------------------------
-- (1) quote_items
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.quote_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  quote_id uuid NOT NULL REFERENCES public.quotes(id) ON DELETE CASCADE,
  product_id uuid REFERENCES public.products(id) ON DELETE SET NULL,
  position integer NOT NULL DEFAULT 0,

  product_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb,
  product_name text NOT NULL,
  product_sku text,

  quantity numeric NOT NULL DEFAULT 1,
  unit text,
  unit_price numeric NOT NULL DEFAULT 0,
  discount numeric NOT NULL DEFAULT 0,
  discount_pct numeric NOT NULL DEFAULT 0,
  line_total numeric NOT NULL DEFAULT 0,
  notes text,

  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_quote_items_quote_id ON public.quote_items (quote_id);
CREATE INDEX IF NOT EXISTS idx_quote_items_product_id ON public.quote_items (product_id);
CREATE INDEX IF NOT EXISTS idx_quote_items_org_id ON public.quote_items (org_id);

ALTER TABLE public.quote_items ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "quote_items_select" ON public.quote_items;
CREATE POLICY "quote_items_select" ON public.quote_items
  FOR SELECT TO authenticated USING (public.user_belongs_to_org(auth.uid(), org_id));

DROP POLICY IF EXISTS "quote_items_insert" ON public.quote_items;
CREATE POLICY "quote_items_insert" ON public.quote_items
  FOR INSERT TO authenticated WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));

DROP POLICY IF EXISTS "quote_items_update" ON public.quote_items;
CREATE POLICY "quote_items_update" ON public.quote_items
  FOR UPDATE TO authenticated
  USING (public.user_belongs_to_org(auth.uid(), org_id))
  WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));

DROP POLICY IF EXISTS "quote_items_delete" ON public.quote_items;
CREATE POLICY "quote_items_delete" ON public.quote_items
  FOR DELETE TO authenticated USING (public.user_belongs_to_org(auth.uid(), org_id));

-- ----------------------------------------------------------------------------
-- (1) quote_approvals — auditoria HITL
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.quote_approvals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  quote_id uuid NOT NULL REFERENCES public.quotes(id) ON DELETE CASCADE,
  action text NOT NULL CHECK (action IN ('approved','rejected','edited','reopened')),
  actor_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  reason text,
  diff jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_quote_approvals_quote_id ON public.quote_approvals (quote_id);
CREATE INDEX IF NOT EXISTS idx_quote_approvals_actor_id ON public.quote_approvals (actor_id);
CREATE INDEX IF NOT EXISTS idx_quote_approvals_org_id ON public.quote_approvals (org_id);

ALTER TABLE public.quote_approvals ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "quote_approvals_select" ON public.quote_approvals;
CREATE POLICY "quote_approvals_select" ON public.quote_approvals
  FOR SELECT TO authenticated USING (public.user_belongs_to_org(auth.uid(), org_id));

DROP POLICY IF EXISTS "quote_approvals_insert" ON public.quote_approvals;
CREATE POLICY "quote_approvals_insert" ON public.quote_approvals
  FOR INSERT TO authenticated WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));

-- ----------------------------------------------------------------------------
-- (4) tg_assign_quote_number — número per-org + expires_at a partir de validity_days
--     (reescreve o do SDR que lia app_settings WHERE id=1)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.tg_assign_quote_number()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.quote_number IS NULL THEN
    NEW.quote_number := public.next_quote_number(NEW.org_id);
  END IF;

  IF NEW.expires_at IS NULL THEN
    NEW.expires_at := now() + (coalesce(NEW.validity_days, 7) || ' days')::interval;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS assign_quote_number ON public.quotes;
CREATE TRIGGER assign_quote_number
  BEFORE INSERT ON public.quotes
  FOR EACH ROW EXECUTE FUNCTION public.tg_assign_quote_number();

-- updated_at automático
DROP TRIGGER IF EXISTS update_quotes_updated_at ON public.quotes;
CREATE TRIGGER update_quotes_updated_at
  BEFORE UPDATE ON public.quotes
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

DROP TRIGGER IF EXISTS update_quote_items_updated_at ON public.quote_items;
CREATE TRIGGER update_quote_items_updated_at
  BEFORE UPDATE ON public.quote_items
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

-- ----------------------------------------------------------------------------
-- (6) FK stock_movements.related_quote_id → quotes(id)
--     (stock_movements nasceu em 20260701000010_catalog.sql sem esta FK)
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns
             WHERE table_schema = 'public' AND table_name = 'stock_movements'
               AND column_name = 'related_quote_id')
     AND NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'stock_movements_related_quote_fk')
  THEN
    ALTER TABLE public.stock_movements
      ADD CONSTRAINT stock_movements_related_quote_fk
      FOREIGN KEY (related_quote_id) REFERENCES public.quotes(id) ON DELETE SET NULL;
  END IF;
END $$;

-- ----------------------------------------------------------------------------
-- (5) consume_stock_atomic(p_quote_id) — baixa de estoque por orçamento, validando org
--     Insere um stock_movement 'sale' (delta negativo) por item; o trigger
--     tg_apply_stock_movement (de 000010) aplica GREATEST(0, stock + delta).
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.consume_stock_atomic(p_quote_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_org_id uuid;
  v_actor  uuid := auth.uid();
  v_count  integer := 0;
BEGIN
  SELECT org_id INTO v_org_id FROM public.quotes WHERE id = p_quote_id;
  IF v_org_id IS NULL THEN
    RAISE EXCEPTION 'quote % não encontrado', p_quote_id USING ERRCODE = 'no_data_found';
  END IF;

  -- Guarda de tenancy: se chamado por usuário autenticado, ele precisa pertencer à org.
  -- service-role (auth.uid() = NULL, RLS bypassada) confia no p_quote_id resolvido no edge.
  IF v_actor IS NOT NULL AND NOT public.user_belongs_to_org(v_actor, v_org_id) THEN
    RAISE EXCEPTION 'acesso negado ao orçamento de outra organização' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.stock_movements (org_id, product_id, delta, reason, related_quote_id, actor_id)
  SELECT v_org_id, qi.product_id, -qi.quantity, 'sale', p_quote_id, v_actor
  FROM public.quote_items qi
  WHERE qi.quote_id = p_quote_id AND qi.product_id IS NOT NULL;

  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END;
$$;

-- ----------------------------------------------------------------------------
-- (7) Realtime publications (UI reativa em /orcamentos)
-- ----------------------------------------------------------------------------
DO $$
DECLARE
  tbl text;
  tables text[] := ARRAY['quotes','quote_items','quote_approvals'];
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    FOREACH tbl IN ARRAY tables LOOP
      IF NOT EXISTS (
        SELECT 1 FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = tbl
      ) THEN
        EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', tbl);
      END IF;
    END LOOP;
  END IF;
END $$;

COMMENT ON TABLE public.quotes IS 'Orçamentos (HITL) org-scoped. quote_number único por org via next_quote_number(org_id). status=paid→deal won (trigger tg_quote_to_deal_stage em 000012).';
COMMENT ON TABLE public.org_commercial_settings IS 'Config comercial + contador de numeração POR ORG. Dissolve o singleton app_settings(id=1) do SDR. ai_engine/ai_model NÃO vivem aqui (usar whatsapp_ai_config.model — R8).';
