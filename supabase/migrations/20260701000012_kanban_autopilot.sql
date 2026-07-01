-- =============================================================================
-- Fase 1 · Épico F1-E4 — Kanban autopilot (quote -> deal)
-- Zernio (Supabase standalone sobre FlowCRM). Spec: ZERNIO_BUILD_PLAN.md §4.3.
--
-- O que faz:
--   1) deals.quote_id (FK -> quotes) + índice único parcial (org_id, quote_id)
--      => no máximo 1 negócio por orçamento, upsert idempotente sob concorrência.
--   2) whatsapp_ai_config.quote_stage_map jsonb => mapa {quote_status: stage_id} por org.
--   3) Função tg_quote_to_deal_stage() (SECURITY DEFINER) + trigger AFTER INSERT/UPDATE
--      OF status ON quotes: cria/atualiza 1 deal por quote, mapeando status->stage
--      (fallback whatsapp_ai_config.lead_stage_id), com paid->won e rejected/expired->lost.
--
-- Substitui o antigo tg_quote_to_lead_stage do Nina. NÃO porta o trigger de enum
-- do SDR (contacts.lead_stage).
-- Base (schema real): deals(title,value,stage_id,contact_id,status deal_status,updated_at),
-- quotes(quote_number,contact_id,status,total,org_id), whatsapp_ai_config(lead_stage_id).
-- =============================================================================

-- 1) deals.quote_id --------------------------------------------------------------
ALTER TABLE public.deals
  ADD COLUMN IF NOT EXISTS quote_id uuid REFERENCES public.quotes(id) ON DELETE SET NULL;

-- Um orçamento referencia no máximo um negócio (idempotência sob concorrência).
CREATE UNIQUE INDEX IF NOT EXISTS deals_org_quote_uniq
  ON public.deals (org_id, quote_id)
  WHERE quote_id IS NOT NULL;

-- 2) whatsapp_ai_config.quote_stage_map ------------------------------------------
ALTER TABLE public.whatsapp_ai_config
  ADD COLUMN IF NOT EXISTS quote_stage_map jsonb DEFAULT '{}'::jsonb;

-- 3) Trigger quote -> deal -------------------------------------------------------
-- Remove o legado do Nina, se existir (substituído por tg_quote_to_deal_stage).
DROP TRIGGER IF EXISTS quote_to_lead_stage_insert ON public.quotes;
DROP TRIGGER IF EXISTS quote_to_lead_stage_update ON public.quotes;
DROP FUNCTION IF EXISTS public.tg_quote_to_lead_stage();

CREATE OR REPLACE FUNCTION public.tg_quote_to_deal_stage()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_cfg    public.whatsapp_ai_config%ROWTYPE;
  v_stage  uuid;
  v_status public.deal_status;
BEGIN
  -- Config de IA por org (org_id é UNIQUE em whatsapp_ai_config; pode não existir).
  SELECT * INTO v_cfg
  FROM public.whatsapp_ai_config
  WHERE org_id = NEW.org_id;

  -- Stage: mapa por status -> fallback lead_stage_id (pode ser NULL).
  v_stage := COALESCE((v_cfg.quote_stage_map ->> NEW.status)::uuid, v_cfg.lead_stage_id);

  -- Status do negócio derivado do status do orçamento.
  v_status := CASE
                WHEN NEW.status = 'paid'                    THEN 'won'
                WHEN NEW.status IN ('rejected', 'expired')  THEN 'lost'
                ELSE 'open'
              END::public.deal_status;

  -- Idempotente por deals.quote_id (índice único parcial deals_org_quote_uniq):
  -- upsert atômico de 1 negócio por orçamento, à prova de concorrência.
  INSERT INTO public.deals (org_id, title, value, stage_id, contact_id, status, quote_id)
  VALUES (NEW.org_id, NEW.quote_number, NEW.total, v_stage, NEW.contact_id, v_status, NEW.id)
  ON CONFLICT (org_id, quote_id) WHERE quote_id IS NOT NULL
  DO UPDATE SET
    stage_id   = COALESCE(EXCLUDED.stage_id, deals.stage_id),
    value      = EXCLUDED.value,
    status     = EXCLUDED.status,
    updated_at = now();

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tg_quote_to_deal_stage_iu ON public.quotes;
CREATE TRIGGER tg_quote_to_deal_stage_iu
  AFTER INSERT OR UPDATE OF status ON public.quotes
  FOR EACH ROW
  EXECUTE FUNCTION public.tg_quote_to_deal_stage();
