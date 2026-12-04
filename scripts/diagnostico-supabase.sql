-- Diagnóstico do histórico de migrations no Supabase.
-- SOMENTE LEITURA: não altera nada e não lê dados de clientes.
-- No SQL Editor, rode uma consulta por vez (selecione o bloco e execute).

-- =============================================================================
-- CONSULTA 1: o que o Supabase acha que já foi aplicado
-- Erro 'relation "supabase_migrations.schema_migrations" does not exist'
-- significa que nenhum histórico foi registrado. Anote e siga para a consulta 2.
-- =============================================================================
select version, name
from supabase_migrations.schema_migrations
order by version;

-- =============================================================================
-- CONSULTA 2: o que realmente existe no banco, por migration
-- =============================================================================
with
tabela(m, nome) as (values
  ('000000','perfis'), ('000000','seguradoras'), ('000000','clientes'), ('000000','interacoes'),
  ('000200','corretores'), ('000200','seguros'), ('000200','renovacoes'), ('000200','cotacoes'),
  ('000200','importacoes'), ('000200','importacao_linhas'),
  ('000400','modelos_importacao'),
  ('000700','renovacao_eventos')
),
tipo(m, nome) as (values
  ('000000','papel_usuario'), ('000000','tipo_pessoa'), ('000000','ramo_seguro'), ('000000','tipo_interacao'),
  ('000200','origem_cliente'), ('000200','situacao_seguro'), ('000200','status_renovacao'),
  ('000200','origem_cotacao'), ('000200','status_cotacao'), ('000200','status_linha_importacao'),
  ('000700','caminho_negociacao'), ('000700','funcao_usuario')
),
valor(m, tipo, rotulo) as (values
  ('000100','ramo_seguro','outro'),
  ('000600','status_renovacao','cotada'), ('000600','status_renovacao','enviada'),
  ('000600','status_renovacao','negociando'), ('000600','status_renovacao','cancelada')
),
coluna(m, tab, col) as (values
  ('000200','clientes','cpf_cnpj'), ('000200','clientes','origem'), ('000200','clientes','nome_normalizado'),
  ('000200','seguradoras','apelidos'), ('000200','seguros','numero_apolice'), ('000200','seguros','premio_liquido'),
  ('000200','seguros','situacao'), ('000200','seguros','comissao_pct'), ('000200','seguros','parcelas'),
  ('000200','seguros','valor_parcela'), ('000200','interacoes','seguro_id'),
  ('000700','cotacoes','comissao_pct'), ('000700','cotacoes','caminho'),
  ('000700','importacoes','seguradora_id'), ('000700','perfis','funcao'), ('000700','perfis','email')
),
funcao(m, nome) as (values
  ('000000','set_updated_at'), ('000000','handle_new_user'), ('000000','papel_atual'), ('000000','eh_admin'),
  ('000200','normalizar_nome'), ('000200','registrar_importacao'),
  ('000300','cadastrar_seguro'),
  ('000400','importar_lote'),
  ('000700','perfis_guardar'), ('000700','renovacoes_registrar_status'),
  ('000700','renovacoes_validar_status'), ('000700','avancar_renovacao')
),
gatilho(m, nome) as (values
  ('000000','on_auth_user_created'),
  ('000200','clientes_nome_normalizado'), ('000200','renovacoes_updated_at'),
  ('000400','modelos_importacao_updated_at'),
  ('000700','perfis_guardar'), ('000700','renovacoes_registrar_status'), ('000700','renovacoes_validar_status')
),
itens(m, item, existe) as (
  select m, 'tabela ' || nome, to_regclass('public.' || nome) is not null from tabela
  union all
  select m, 'tipo ' || nome, to_regtype('public.' || nome) is not null from tipo
  union all
  select v.m, 'valor ' || v.tipo || '.' || v.rotulo,
         exists (select 1 from pg_enum e where e.enumtypid = to_regtype('public.' || v.tipo) and e.enumlabel = v.rotulo)
  from valor v
  union all
  select c.m, 'coluna ' || c.tab || '.' || c.col,
         exists (select 1 from information_schema.columns i
                 where i.table_schema = 'public' and i.table_name = c.tab and i.column_name = c.col)
  from coluna c
  union all
  select f.m, 'função ' || f.nome,
         exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = f.nome)
  from funcao f
  union all
  select g.m, 'gatilho ' || g.nome,
         exists (select 1 from pg_trigger t where t.tgname = g.nome and not t.tgisinternal)
  from gatilho g
  union all
  select '000500', 'importar_lote corrige o ramo',
         exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
                 and p.proname = 'importar_lote' and p.prosrc like '%ramo = excluded.ramo%')
  union all
  -- query_to_xml só executa o select se a tabela existir, evitando erro em banco incompleto.
  select '000800', 'corretora Dani (sigla D)',
         case when to_regclass('public.corretores') is null then false
         else (xpath('/row/n/text()', query_to_xml(
                 'select count(*) as n from public.corretores where sigla = ''D''', false, true, '')))[1]::text::int > 0
         end
)
select '20261017' || m as migration,
       case when bool_and(existe) then 'completa'
            when bool_or(existe) then 'PARCIAL'
            else 'ausente' end as situacao,
       count(*) filter (where existe) || ' de ' || count(*) as itens,
       coalesce(string_agg(item, ', ' order by item) filter (where not existe), '') as faltando
from itens
group by m
order by m;

-- =============================================================================
-- CONSULTA 3: segurança. Tabelas do schema public sem RLS ou acessíveis sem login.
-- O esperado é rls_ligado = true e anon_le = false em todas as linhas.
-- =============================================================================
select c.relname as tabela,
       c.relrowsecurity as rls_ligado,
       has_table_privilege('anon', c.oid, 'select') as anon_le,
       (select count(*) from pg_policy p where p.polrelid = c.oid) as policies
from pg_class c
where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
order by c.relname;
