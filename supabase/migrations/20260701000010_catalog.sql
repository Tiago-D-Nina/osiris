-- ============================================================================
-- ZERNIO · Fase F1 / Épico E1 — Catálogo + Busca Híbrida  (§4.1)
-- migration: 20260701000010_catalog.sql
-- ----------------------------------------------------------------------------
-- O QUE FAZ:
--   • Habilita extensões (schema `extensions`, padrão Supabase):
--       vector (pgvector + HNSW), pg_trgm (fuzzy/typo), unaccent, pgcrypto (digest).
--   • Cria o catálogo MULTI-TENANT (org_id) já com RLS 4-policy [RLS-ORG]:
--       product_categories (satélite p/ FK + metadata de busca)
--       products                (real + extensões do pivot SDR)
--       product_search_index    (embedding vector(768) + tsvector pt-BR + HNSW)
--       product_synonyms · catalog_uploads · stock_movements
--   • Índices: HNSW cosine (m=16, ef_construction=200), GIN tsvector,
--       GIN trigram em products.name / products.sku / product_synonyms.term.
--   • Sincroniza product_search_index STAMPANDO org_id (corrige o vazamento
--       cross-org: a função single-tenant do SDR não gravava org_id).
--   • Estoque com consumo atômico via trigger (stock_movements → products).
--   • RPCs org-scoped SECURITY DEFINER (RRF k=60): hybrid_search_products_v2 e
--       expand_query_with_synonyms — recebem `p_org_id` como 1º parâmetro e
--       FILTRAM por org no corpo (defesa contra service-role com RLS bypassada).
--
-- R4 — ENGINE ÚNICO DE EMBEDDING (Gemini 768d):
--   TODO embedding (ingestão E query) usa Gemini `text-embedding-004` (768 dims).
--   NÃO recriamos o toggle OpenAI/Gemini do SDR: alternar engines na mesma
--   dimensão 768 produz espaços vetoriais incompatíveis (cosine sem sentido).
--   O edge `search-products` deve embutir a query com Gemini-only; qualquer
--   troca de engine invalida o embedding-cache. FlowCRM não tem OPENAI_API_KEY.
--
-- Tenancy real = profiles.org_id. Helpers do schema-base (JÁ existem):
--   public.user_belongs_to_org(uid, org_id) · public.has_role(uid, org_id, role)
--   public.get_user_org_id(uid) · public.update_updated_at_column()
--   enum public.app_role = ('owner','admin','member').
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 0. Extensões
-- ----------------------------------------------------------------------------
CREATE EXTENSION IF NOT EXISTS vector    SCHEMA extensions;  -- embedding + HNSW cosine
CREATE EXTENSION IF NOT EXISTS pg_trgm   SCHEMA extensions;  -- similaridade trigram (typos)
CREATE EXTENSION IF NOT EXISTS unaccent  SCHEMA extensions;  -- normalização de acentos (query-time)
CREATE EXTENSION IF NOT EXISTS pgcrypto  SCHEMA extensions;  -- digest() p/ content_hash do índice

-- ----------------------------------------------------------------------------
-- 1. product_categories  (satélite: alvo do FK products.category_id + nome p/ busca)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.product_categories (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id      uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  name        text NOT NULL,
  color       text NOT NULL DEFAULT '#3b82f6',
  position    integer NOT NULL DEFAULT 0,
  is_active   boolean NOT NULL DEFAULT true,
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_product_categories_org ON public.product_categories (org_id);

ALTER TABLE public.product_categories ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "product_categories_select" ON public.product_categories;
CREATE POLICY "product_categories_select" ON public.product_categories
  FOR SELECT TO authenticated USING (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "product_categories_insert" ON public.product_categories;
CREATE POLICY "product_categories_insert" ON public.product_categories
  FOR INSERT TO authenticated WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "product_categories_update" ON public.product_categories;
CREATE POLICY "product_categories_update" ON public.product_categories
  FOR UPDATE TO authenticated
  USING (public.user_belongs_to_org(auth.uid(), org_id))
  WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "product_categories_delete" ON public.product_categories;
CREATE POLICY "product_categories_delete" ON public.product_categories
  FOR DELETE TO authenticated
  USING (public.has_role(auth.uid(), org_id, 'owner') OR public.has_role(auth.uid(), org_id, 'admin'));

-- ----------------------------------------------------------------------------
-- 2. products  (real: id/name/description/price/sku/stock_quantity/category_id/
--     is_active/cover_image_url  +  extensões do pivot SDR:
--     unit/brand/supplier/package_qty/tax_rate/custom/ext_id)  + org_id
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.products (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id          uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  name            text NOT NULL,
  description     text,
  price           numeric NOT NULL DEFAULT 0,
  sku             text,
  stock_quantity  integer NOT NULL DEFAULT 0,
  category_id     uuid REFERENCES public.product_categories(id) ON DELETE SET NULL,
  is_active       boolean NOT NULL DEFAULT true,
  cover_image_url text,
  -- extensões do pivot (catálogos genéricos):
  unit            text,
  brand           text,
  supplier        text,
  package_qty     numeric,
  tax_rate        numeric DEFAULT 0,
  custom          jsonb NOT NULL DEFAULT '{}'::jsonb,
  ext_id          text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_products_org      ON public.products (org_id);
CREATE INDEX IF NOT EXISTS idx_products_category ON public.products (category_id);
CREATE INDEX IF NOT EXISTS idx_products_ext_id   ON public.products (ext_id);
-- Trigram GIN p/ fuzzy match resiliente a typos:
CREATE INDEX IF NOT EXISTS idx_products_name_trgm
  ON public.products USING gin (name extensions.gin_trgm_ops);
CREATE INDEX IF NOT EXISTS idx_products_sku_trgm
  ON public.products USING gin (sku  extensions.gin_trgm_ops);
-- Unicidade org-scoped p/ UPSERT do import CSV (partial: permite múltiplos NULL):
CREATE UNIQUE INDEX IF NOT EXISTS products_org_sku_uniq
  ON public.products (org_id, sku)    WHERE sku    IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS products_org_ext_id_uniq
  ON public.products (org_id, ext_id) WHERE ext_id IS NOT NULL;

ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "products_select" ON public.products;
CREATE POLICY "products_select" ON public.products
  FOR SELECT TO authenticated USING (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "products_insert" ON public.products;
CREATE POLICY "products_insert" ON public.products
  FOR INSERT TO authenticated WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "products_update" ON public.products;
CREATE POLICY "products_update" ON public.products
  FOR UPDATE TO authenticated
  USING (public.user_belongs_to_org(auth.uid(), org_id))
  WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "products_delete" ON public.products;
CREATE POLICY "products_delete" ON public.products
  FOR DELETE TO authenticated
  USING (public.has_role(auth.uid(), org_id, 'owner') OR public.has_role(auth.uid(), org_id, 'admin'));

-- ----------------------------------------------------------------------------
-- 3. product_search_index  (real + org_id; embedding Gemini 768d + tsvector pt-BR)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.product_search_index (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id           uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  product_id       uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  search_text      text NOT NULL,
  embedding        extensions.vector(768),                                  -- Gemini 768d (R4)
  search_tsv       tsvector GENERATED ALWAYS AS (
                     to_tsvector('portuguese', search_text)                 -- BM25 pt-BR
                   ) STORED,
  content_hash     text NOT NULL,                                           -- evita re-embedding
  metadata         jsonb NOT NULL DEFAULT '{}'::jsonb,                      -- filtros pós-busca sem JOIN
  embedding_status text NOT NULL DEFAULT 'pending'
                     CHECK (embedding_status IN ('pending','processing','ready','error')),
  error_message    text,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT unique_product_search UNIQUE (product_id)
);
CREATE INDEX IF NOT EXISTS idx_psi_org ON public.product_search_index (org_id);
-- HNSW cosine (mesma config do RAG V2):
CREATE INDEX IF NOT EXISTS idx_product_search_embedding
  ON public.product_search_index
  USING hnsw (embedding extensions.vector_cosine_ops)
  WITH (m = 16, ef_construction = 200);
CREATE INDEX IF NOT EXISTS idx_product_search_tsv
  ON public.product_search_index USING gin (search_tsv);
CREATE INDEX IF NOT EXISTS idx_product_search_status
  ON public.product_search_index (embedding_status);
CREATE INDEX IF NOT EXISTS idx_product_search_metadata
  ON public.product_search_index USING gin (metadata);

ALTER TABLE public.product_search_index ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "product_search_index_select" ON public.product_search_index;
CREATE POLICY "product_search_index_select" ON public.product_search_index
  FOR SELECT TO authenticated USING (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "product_search_index_insert" ON public.product_search_index;
CREATE POLICY "product_search_index_insert" ON public.product_search_index
  FOR INSERT TO authenticated WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "product_search_index_update" ON public.product_search_index;
CREATE POLICY "product_search_index_update" ON public.product_search_index
  FOR UPDATE TO authenticated
  USING (public.user_belongs_to_org(auth.uid(), org_id))
  WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "product_search_index_delete" ON public.product_search_index;
CREATE POLICY "product_search_index_delete" ON public.product_search_index
  FOR DELETE TO authenticated
  USING (public.has_role(auth.uid(), org_id, 'owner') OR public.has_role(auth.uid(), org_id, 'admin'));

-- ----------------------------------------------------------------------------
-- 4. product_synonyms  (real: term/canonical_term/product_id/weight)  + org_id
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.product_synonyms (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id         uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  term           text NOT NULL,
  canonical_term text,
  product_id     uuid REFERENCES public.products(id) ON DELETE CASCADE,
  weight         numeric NOT NULL DEFAULT 1.0,
  created_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_product_synonyms_org ON public.product_synonyms (org_id);
CREATE INDEX IF NOT EXISTS idx_product_synonyms_term
  ON public.product_synonyms USING gin (term extensions.gin_trgm_ops);
CREATE INDEX IF NOT EXISTS idx_product_synonyms_product_id ON public.product_synonyms (product_id);

ALTER TABLE public.product_synonyms ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "product_synonyms_select" ON public.product_synonyms;
CREATE POLICY "product_synonyms_select" ON public.product_synonyms
  FOR SELECT TO authenticated USING (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "product_synonyms_insert" ON public.product_synonyms;
CREATE POLICY "product_synonyms_insert" ON public.product_synonyms
  FOR INSERT TO authenticated WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "product_synonyms_update" ON public.product_synonyms;
CREATE POLICY "product_synonyms_update" ON public.product_synonyms
  FOR UPDATE TO authenticated
  USING (public.user_belongs_to_org(auth.uid(), org_id))
  WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "product_synonyms_delete" ON public.product_synonyms;
CREATE POLICY "product_synonyms_delete" ON public.product_synonyms
  FOR DELETE TO authenticated
  USING (public.has_role(auth.uid(), org_id, 'owner') OR public.has_role(auth.uid(), org_id, 'admin'));

-- ----------------------------------------------------------------------------
-- 5. catalog_uploads  (real + org_id)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.catalog_uploads (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id         uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  filename       text NOT NULL,
  storage_path   text NOT NULL,
  status         text NOT NULL DEFAULT 'pending'
                   CHECK (status IN ('pending','processing','completed','failed','cancelled')),
  total_rows     integer NOT NULL DEFAULT 0,
  processed_rows integer NOT NULL DEFAULT 0,
  inserted_rows  integer NOT NULL DEFAULT 0,
  updated_rows   integer NOT NULL DEFAULT 0,
  failed_rows    integer NOT NULL DEFAULT 0,
  error_report   jsonb NOT NULL DEFAULT '[]'::jsonb,
  column_mapping jsonb NOT NULL DEFAULT '{}'::jsonb,
  options        jsonb NOT NULL DEFAULT '{}'::jsonb,  -- { upsert_by:'sku'|'ext_id', deactivate_missing:false }
  uploaded_by    uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  started_at     timestamptz,
  finished_at    timestamptz,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_catalog_uploads_org        ON public.catalog_uploads (org_id);
CREATE INDEX IF NOT EXISTS idx_catalog_uploads_status     ON public.catalog_uploads (status);
CREATE INDEX IF NOT EXISTS idx_catalog_uploads_created_at ON public.catalog_uploads (created_at DESC);

ALTER TABLE public.catalog_uploads ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "catalog_uploads_select" ON public.catalog_uploads;
CREATE POLICY "catalog_uploads_select" ON public.catalog_uploads
  FOR SELECT TO authenticated USING (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "catalog_uploads_insert" ON public.catalog_uploads;
CREATE POLICY "catalog_uploads_insert" ON public.catalog_uploads
  FOR INSERT TO authenticated WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "catalog_uploads_update" ON public.catalog_uploads;
CREATE POLICY "catalog_uploads_update" ON public.catalog_uploads
  FOR UPDATE TO authenticated
  USING (public.user_belongs_to_org(auth.uid(), org_id))
  WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "catalog_uploads_delete" ON public.catalog_uploads;
CREATE POLICY "catalog_uploads_delete" ON public.catalog_uploads
  FOR DELETE TO authenticated
  USING (public.has_role(auth.uid(), org_id, 'owner') OR public.has_role(auth.uid(), org_id, 'admin'));

-- ----------------------------------------------------------------------------
-- 6. stock_movements  (real + org_id; consumo atômico de estoque)
--    related_quote_id fica SEM FK aqui — public.quotes nasce na migration de
--    Orçamento (§4.2); a FK pode ser adicionada lá.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.stock_movements (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id           uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  product_id       uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  delta            integer NOT NULL,
  reason           text NOT NULL CHECK (reason IN (
                     'manual_adjust','purchase','sale','quote_reserved','quote_released','inventory'
                   )),
  related_quote_id uuid,
  notes            text,
  actor_id         uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_stock_movements_org     ON public.stock_movements (org_id);
CREATE INDEX IF NOT EXISTS idx_stock_movements_product ON public.stock_movements (product_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_stock_movements_reason  ON public.stock_movements (reason);

ALTER TABLE public.stock_movements ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "stock_movements_select" ON public.stock_movements;
CREATE POLICY "stock_movements_select" ON public.stock_movements
  FOR SELECT TO authenticated USING (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "stock_movements_insert" ON public.stock_movements;
CREATE POLICY "stock_movements_insert" ON public.stock_movements
  FOR INSERT TO authenticated WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "stock_movements_update" ON public.stock_movements;
CREATE POLICY "stock_movements_update" ON public.stock_movements
  FOR UPDATE TO authenticated
  USING (public.user_belongs_to_org(auth.uid(), org_id))
  WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));
DROP POLICY IF EXISTS "stock_movements_delete" ON public.stock_movements;
CREATE POLICY "stock_movements_delete" ON public.stock_movements
  FOR DELETE TO authenticated
  USING (public.has_role(auth.uid(), org_id, 'owner') OR public.has_role(auth.uid(), org_id, 'admin'));

-- ----------------------------------------------------------------------------
-- 7. updated_at (reusa public.update_updated_at_column() do schema-base)
-- ----------------------------------------------------------------------------
DROP TRIGGER IF EXISTS set_updated_at_product_categories ON public.product_categories;
CREATE TRIGGER set_updated_at_product_categories
  BEFORE UPDATE ON public.product_categories
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

DROP TRIGGER IF EXISTS set_updated_at_products ON public.products;
CREATE TRIGGER set_updated_at_products
  BEFORE UPDATE ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

DROP TRIGGER IF EXISTS set_updated_at_product_search_index ON public.product_search_index;
CREATE TRIGGER set_updated_at_product_search_index
  BEFORE UPDATE ON public.product_search_index
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

DROP TRIGGER IF EXISTS set_updated_at_catalog_uploads ON public.catalog_uploads;
CREATE TRIGGER set_updated_at_catalog_uploads
  BEFORE UPDATE ON public.catalog_uploads
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

-- ----------------------------------------------------------------------------
-- 8. Montagem do search_text + metadata (denormalizados p/ embedding e filtros)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.build_product_search_text(p_product_id uuid)
RETURNS text
LANGUAGE plpgsql
STABLE
SET search_path = public
AS $$
DECLARE
  prod   record;
  result text := '';
BEGIN
  SELECT p.name, p.description, p.sku, p.brand, p.unit, pc.name AS cat_name
    INTO prod
  FROM public.products p
  LEFT JOIN public.product_categories pc ON pc.id = p.category_id
  WHERE p.id = p_product_id;

  IF NOT FOUND THEN
    RETURN '';
  END IF;

  result := prod.name;
  IF prod.cat_name    IS NOT NULL                       THEN result := result || ' | Categoria: ' || prod.cat_name; END IF;
  IF prod.brand       IS NOT NULL AND prod.brand <> ''  THEN result := result || ' | Marca: '     || prod.brand;    END IF;
  IF prod.description IS NOT NULL AND prod.description <> '' THEN result := result || ' | ' || prod.description;    END IF;
  IF prod.unit        IS NOT NULL AND prod.unit  <> ''  THEN result := result || ' | Unidade: '   || prod.unit;     END IF;
  IF prod.sku         IS NOT NULL AND prod.sku   <> ''  THEN result := result || ' | SKU: '        || prod.sku;      END IF;
  RETURN result;
END;
$$;

CREATE OR REPLACE FUNCTION public.build_product_search_metadata(p_product_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = public
AS $$
DECLARE
  result jsonb;
BEGIN
  SELECT jsonb_build_object(
    'org_id',          p.org_id,
    'price',           p.price,
    'stock_quantity',  p.stock_quantity,
    'is_active',       p.is_active,
    'category_id',     p.category_id,
    'category_name',   pc.name,
    'sku',             p.sku,
    'unit',            p.unit,
    'brand',           p.brand,
    'cover_image_url', p.cover_image_url
  )
  INTO result
  FROM public.products p
  LEFT JOIN public.product_categories pc ON pc.id = p.category_id
  WHERE p.id = p_product_id;

  RETURN COALESCE(result, '{}'::jsonb);
END;
$$;

-- Upsert do índice — SECURITY DEFINER e COPIA org_id de products (fix vazamento).
-- Marca 'pending' p/ o edge `generate-product-embeddings` gerar o vetor Gemini.
CREATE OR REPLACE FUNCTION public.upsert_product_search_index(p_product_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_org_id         uuid;
  new_search_text  text;
  new_metadata     jsonb;
  new_hash         text;
  existing_hash    text;
BEGIN
  SELECT org_id INTO v_org_id FROM public.products WHERE id = p_product_id;

  IF v_org_id IS NULL THEN            -- produto inexistente → remove do índice
    DELETE FROM public.product_search_index WHERE product_id = p_product_id;
    RETURN;
  END IF;

  new_search_text := public.build_product_search_text(p_product_id);
  new_metadata    := public.build_product_search_metadata(p_product_id);
  new_hash        := encode(extensions.digest(new_search_text, 'sha256'), 'hex');

  SELECT content_hash INTO existing_hash
  FROM public.product_search_index WHERE product_id = p_product_id;

  IF existing_hash IS NOT NULL AND existing_hash = new_hash THEN
    -- texto igual: só reflete metadata (preço/estoque) e reafirma org_id
    UPDATE public.product_search_index
    SET metadata = new_metadata, org_id = v_org_id, updated_at = now()
    WHERE product_id = p_product_id;
    RETURN;
  END IF;

  INSERT INTO public.product_search_index
    (org_id, product_id, search_text, content_hash, metadata, embedding_status)
  VALUES
    (v_org_id, p_product_id, new_search_text, new_hash, new_metadata, 'pending')
  ON CONFLICT (product_id) DO UPDATE SET
    org_id           = EXCLUDED.org_id,
    search_text      = EXCLUDED.search_text,
    content_hash     = EXCLUDED.content_hash,
    metadata         = EXCLUDED.metadata,
    embedding        = NULL,
    embedding_status = 'pending',
    error_message    = NULL,
    updated_at       = now();
END;
$$;

CREATE OR REPLACE FUNCTION public.trigger_product_search_sync()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    DELETE FROM public.product_search_index WHERE product_id = OLD.id;
    RETURN OLD;
  END IF;
  PERFORM public.upsert_product_search_index(NEW.id);
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_products_search_sync ON public.products;
CREATE TRIGGER trg_products_search_sync
  AFTER INSERT OR UPDATE OR DELETE ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.trigger_product_search_sync();

-- ----------------------------------------------------------------------------
-- 9. Estoque: aplica delta ao produto (mesma org) de forma atômica
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.tg_apply_stock_movement()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  UPDATE public.products
  SET stock_quantity = GREATEST(0, stock_quantity + NEW.delta),
      updated_at     = now()
  WHERE id = NEW.product_id
    AND org_id = NEW.org_id;      -- guarda cross-org
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS apply_stock_movement ON public.stock_movements;
CREATE TRIGGER apply_stock_movement
  AFTER INSERT ON public.stock_movements
  FOR EACH ROW EXECUTE FUNCTION public.tg_apply_stock_movement();

-- ----------------------------------------------------------------------------
-- 10. RPC: hybrid_search_products_v2  (org-scoped · RRF k=60 · SECURITY DEFINER)
--     Sinais fundidos por RRF: vetor cosine (HNSW, Gemini 768d) + BM25
--     (ts_rank_cd 'portuguese') + trigram (extensions.similarity name/sku).
--     p_org_id é o 1º parâmetro e filtra TODO o corpo. Guarda: chamadas de
--     usuário (auth.uid() != NULL) só acessam a própria org; service-role
--     (auth.uid() = NULL, RLS bypassada) confia no p_org_id resolvido no edge.
-- ----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.hybrid_search_products_v2(
  uuid, extensions.vector(768), text, text[], int, float, float, float, int,
  boolean, uuid, numeric, numeric, boolean, float
);
CREATE OR REPLACE FUNCTION public.hybrid_search_products_v2(
  p_org_id           uuid,
  query_embedding    extensions.vector(768),
  query_text         text,
  query_expansions   text[]   DEFAULT NULL,
  match_count        int      DEFAULT 10,
  vector_weight      float    DEFAULT 0.5,
  text_weight        float    DEFAULT 0.3,
  trigram_weight     float    DEFAULT 0.2,
  rrf_k              int      DEFAULT 60,
  filter_active_only boolean  DEFAULT true,
  filter_category_id uuid     DEFAULT NULL,
  filter_min_price   numeric  DEFAULT NULL,
  filter_max_price   numeric  DEFAULT NULL,
  filter_in_stock    boolean  DEFAULT false,
  min_score          float    DEFAULT 0
)
RETURNS TABLE (
  id                 uuid,
  product_id         uuid,
  search_text        text,
  metadata           jsonb,
  vector_similarity  float,
  text_rank          float,
  trigram_similarity float,
  rrf_score          float
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions   -- extensions p/ operador <=> e similarity()
AS $$
DECLARE
  ts_query   text;
  trgm_query text;
BEGIN
  -- Guarda de tenancy (defesa contra p_org_id forjado por usuário autenticado)
  IF auth.uid() IS NOT NULL AND NOT public.user_belongs_to_org(auth.uid(), p_org_id) THEN
    RAISE EXCEPTION 'acesso negado à organização %', p_org_id USING errcode = '42501';
  END IF;

  IF query_expansions IS NOT NULL AND array_length(query_expansions, 1) > 0 THEN
    ts_query   := query_text || ' ' || array_to_string(query_expansions, ' ');
    trgm_query := query_text || ' ' || array_to_string(query_expansions, ' ');
  ELSE
    ts_query   := query_text;
    trgm_query := query_text;
  END IF;

  RETURN QUERY
  WITH
  filtered AS (
    SELECT psi.*
    FROM public.product_search_index psi
    WHERE psi.org_id = p_org_id                               -- <<< ISOLAMENTO POR ORG
      AND psi.embedding_status = 'ready'
      AND psi.embedding IS NOT NULL
      AND (NOT filter_active_only OR (psi.metadata->>'is_active')::boolean = true)
      AND (filter_category_id IS NULL OR (psi.metadata->>'category_id')::uuid = filter_category_id)
      AND (filter_min_price IS NULL OR (psi.metadata->>'price')::numeric >= filter_min_price)
      AND (filter_max_price IS NULL OR (psi.metadata->>'price')::numeric <= filter_max_price)
      AND (NOT filter_in_stock OR (psi.metadata->>'stock_quantity')::int > 0)
  ),
  vector_results AS (
    SELECT
      f.id AS vid,
      1 - (f.embedding <=> query_embedding) AS similarity,
      ROW_NUMBER() OVER (ORDER BY f.embedding <=> query_embedding) AS vrank
    FROM filtered f
    ORDER BY f.embedding <=> query_embedding
    LIMIT match_count * 4
  ),
  text_results AS (
    SELECT
      f.id AS tid,
      ts_rank_cd(f.search_tsv, plainto_tsquery('portuguese', ts_query)) AS rank,
      ROW_NUMBER() OVER (
        ORDER BY ts_rank_cd(f.search_tsv, plainto_tsquery('portuguese', ts_query)) DESC
      ) AS trank
    FROM filtered f
    WHERE f.search_tsv @@ plainto_tsquery('portuguese', ts_query)
    ORDER BY rank DESC
    LIMIT match_count * 4
  ),
  trigram_results AS (
    SELECT
      f.id AS gid,
      GREATEST(
        extensions.similarity(coalesce(p.name, ''), trgm_query),
        extensions.similarity(coalesce(p.sku,  ''), trgm_query)
      ) AS sim,
      ROW_NUMBER() OVER (
        ORDER BY GREATEST(
          extensions.similarity(coalesce(p.name, ''), trgm_query),
          extensions.similarity(coalesce(p.sku,  ''), trgm_query)
        ) DESC
      ) AS grank
    FROM filtered f
    JOIN public.products p ON p.id = f.product_id AND p.org_id = p_org_id
    WHERE extensions.similarity(coalesce(p.name, ''), trgm_query) > 0.15
       OR extensions.similarity(coalesce(p.sku,  ''), trgm_query) > 0.15
    ORDER BY sim DESC
    LIMIT match_count * 4
  ),
  combined AS (
    SELECT
      COALESCE(v.vid, t.tid, g.gid) AS combined_id,
      COALESCE(v.similarity, 0)::float AS vec_sim,
      COALESCE(t.rank, 0)::float AS txt_rank,
      COALESCE(g.sim, 0)::float AS trgm_sim,
      (
        vector_weight  * (1.0 / (rrf_k + COALESCE(v.vrank,  match_count * 4 + 1)))
      + text_weight    * (1.0 / (rrf_k + COALESCE(t.trank,  match_count * 4 + 1)))
      + trigram_weight * (1.0 / (rrf_k + COALESCE(g.grank,  match_count * 4 + 1)))
      )::float AS combined_rrf_score
    FROM vector_results v
    FULL OUTER JOIN text_results t     ON v.vid = t.tid
    FULL OUTER JOIN trigram_results g  ON COALESCE(v.vid, t.tid) = g.gid
  )
  SELECT
    psi.id,
    psi.product_id,
    psi.search_text,
    psi.metadata,
    c.vec_sim,
    c.txt_rank,
    c.trgm_sim,
    c.combined_rrf_score
  FROM combined c
  JOIN public.product_search_index psi ON psi.id = c.combined_id
  WHERE c.combined_rrf_score >= min_score
  ORDER BY c.combined_rrf_score DESC
  LIMIT match_count;
END;
$$;

GRANT EXECUTE ON FUNCTION public.hybrid_search_products_v2(
  uuid, extensions.vector(768), text, text[], int, float, float, float, int,
  boolean, uuid, numeric, numeric, boolean, float
) TO authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 11. RPC: expand_query_with_synonyms  (org-scoped · SECURITY DEFINER)
--     Expande o termo via product_synonyms (match exato / trigram / ILIKE)
--     restrito a p_org_id → array de termos canônicos que melhoram a busca.
-- ----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.expand_query_with_synonyms(uuid, text, float, int);
CREATE OR REPLACE FUNCTION public.expand_query_with_synonyms(
  p_org_id             uuid,
  query_text           text,
  similarity_threshold float DEFAULT 0.35,
  max_expansions       int   DEFAULT 10
)
RETURNS text[]
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  result text[];
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.user_belongs_to_org(auth.uid(), p_org_id) THEN
    RAISE EXCEPTION 'acesso negado à organização %', p_org_id USING errcode = '42501';
  END IF;

  SELECT array_agg(DISTINCT canonical_term ORDER BY canonical_term)
    INTO result
  FROM (
    SELECT ps.canonical_term
    FROM public.product_synonyms ps
    WHERE ps.org_id = p_org_id                                -- <<< ISOLAMENTO POR ORG
      AND ps.canonical_term IS NOT NULL
      AND (
        lower(ps.term) = lower(query_text)
        OR extensions.similarity(lower(ps.term), lower(query_text)) >= similarity_threshold
        OR query_text ILIKE '%' || ps.term || '%'
      )
    ORDER BY extensions.similarity(lower(ps.term), lower(query_text)) DESC NULLS LAST
    LIMIT max_expansions
  ) sub;

  RETURN COALESCE(result, ARRAY[]::text[]);
END;
$$;

GRANT EXECUTE ON FUNCTION public.expand_query_with_synonyms(uuid, text, float, int)
  TO authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 12. Storage: bucket privado `catalog-uploads` (CSV) com policy por prefixo {org_id}/
--     (F1-E1-T2). Objetos gravados sob `<org_id>/arquivo.csv`.
-- ----------------------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'catalog-uploads', 'catalog-uploads', false, 52428800, -- 50 MB
  ARRAY['text/csv','application/vnd.ms-excel','application/csv','text/plain']
)
ON CONFLICT (id) DO NOTHING;

DROP POLICY IF EXISTS "catalog-uploads org read"   ON storage.objects;
CREATE POLICY "catalog-uploads org read" ON storage.objects
  FOR SELECT TO authenticated
  USING (bucket_id = 'catalog-uploads'
         AND (storage.foldername(name))[1] = public.get_user_org_id(auth.uid())::text);

DROP POLICY IF EXISTS "catalog-uploads org insert" ON storage.objects;
CREATE POLICY "catalog-uploads org insert" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'catalog-uploads'
              AND (storage.foldername(name))[1] = public.get_user_org_id(auth.uid())::text);

DROP POLICY IF EXISTS "catalog-uploads org update" ON storage.objects;
CREATE POLICY "catalog-uploads org update" ON storage.objects
  FOR UPDATE TO authenticated
  USING (bucket_id = 'catalog-uploads'
         AND (storage.foldername(name))[1] = public.get_user_org_id(auth.uid())::text);

DROP POLICY IF EXISTS "catalog-uploads org delete" ON storage.objects;
CREATE POLICY "catalog-uploads org delete" ON storage.objects
  FOR DELETE TO authenticated
  USING (bucket_id = 'catalog-uploads'
         AND (storage.foldername(name))[1] = public.get_user_org_id(auth.uid())::text);

-- ----------------------------------------------------------------------------
-- 13. Realtime (UI reativa em /catalogo/estoque) — idempotente e guardado
-- ----------------------------------------------------------------------------
DO $$
DECLARE
  tbl    text;
  tables text[] := ARRAY['products','product_search_index','catalog_uploads','stock_movements'];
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