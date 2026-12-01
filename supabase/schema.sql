-- A.A.I.T.A & PCD — esquema do banco de dados (PostgreSQL / Supabase)
-- Cobre: usuários e papéis, cursos, matrículas, presença, notas, vagas, currículos,
-- seleção (envios, gostou/não gostou, apto/não apto), pagamentos/recibos e contratos.

create extension if not exists pgcrypto;

create type papel as enum ('aluno','empresa','professor','selecionador','diretoria');
create type canal_envio as enum ('painel','email','whatsapp');
create type avaliacao as enum ('em_analise','apto','nao_apto');
create type regiao_br as enum ('Norte','Nordeste','Centro-Oeste','Sudeste','Sul');
create type situacao_acesso as enum ('pendente','aprovado','recusado','suspenso');

-- Perfis (1:1 com auth.users no Supabase; id = auth.uid())
create table perfis (
  id uuid primary key default gen_random_uuid(),
  papel papel not null,
  nome text not null,
  email text not null unique,
  telefone text,
  acesso situacao_acesso not null default 'pendente', -- ativação aprovada pela diretoria
  aprovado_por uuid references perfis(id),
  aprovado_em timestamptz,
  criado_em timestamptz not null default now()
);

create table alunos (
  perfil_id uuid primary key references perfis(id) on delete cascade,
  nascimento date,
  pcd boolean not null default false,
  uf char(2),
  cidade text,
  regiao regiao_br,   -- derivada da UF; usada para separar alunos, currículos e empresas por setor regional
  turno text,
  responsavel_nome text,
  responsavel_telefone text,
  ensino_medio_concluido boolean not null default false,
  primeira_matricula date
);

create table empresas (
  perfil_id uuid primary key references perfis(id) on delete cascade,
  razao_social text not null,
  cnpj text,
  whatsapp text,
  uf char(2),
  cidade text,
  regiao regiao_br,
  funcionarios_cota int not null default 0,   -- base de cálculo da cota 5–15% (sem gestão/superior)
  contrato_inicio date,
  contrato_meses int not null default 24 check (contrato_meses >= 24),
  mensalidade numeric(12,2)
);

create table cursos (
  id uuid primary key default gen_random_uuid(),
  operacao text not null,
  nome text not null,
  carga_horaria int,
  ativo boolean not null default true
);

create table materias (
  id uuid primary key default gen_random_uuid(),
  curso_id uuid not null references cursos(id) on delete cascade,
  nome text not null,
  professor_id uuid references perfis(id)
);

create table aulas (
  id uuid primary key default gen_random_uuid(),
  materia_id uuid not null references materias(id) on delete cascade,
  titulo text not null,
  video_url text,
  ordem int not null default 0
);

-- Um aluno só se matricula em outro curso após encerrar o vigente
create table matriculas (
  id uuid primary key default gen_random_uuid(),
  aluno_id uuid not null references alunos(perfil_id) on delete cascade,
  curso_id uuid not null references cursos(id),
  inicio date not null default current_date,
  encerrada_em date,
  situacao text not null default 'em_formacao' check (situacao in ('em_formacao','concluido','desligado')),
  motivo_desligamento text
);
create unique index uma_matricula_vigente on matriculas(aluno_id) where encerrada_em is null;


-- Provas: cada pergunta registra qual professor (ou a diretoria) a criou
create table questoes (
  id uuid primary key default gen_random_uuid(),
  materia_id uuid not null references materias(id) on delete cascade,
  enunciado text not null,
  alternativas text[] not null check (array_length(alternativas,1) between 2 and 5),
  correta int not null,
  ordem int not null default 0,
  autor_id uuid references perfis(id),          -- quem criou (professor ou diretoria)
  criada_em timestamptz not null default now(),
  editada_por uuid references perfis(id),
  editada_em timestamptz
);
create index on questoes(materia_id, ordem);

create table presencas (
  matricula_id uuid references matriculas(id) on delete cascade,
  aula_id uuid references aulas(id) on delete cascade,
  presente boolean not null default false,
  primary key (matricula_id, aula_id)
);

create table notas (
  id uuid primary key default gen_random_uuid(),
  matricula_id uuid not null references matriculas(id) on delete cascade,
  materia_id uuid not null references materias(id),
  tipo text not null,
  valor numeric(4,2) check (valor between 0 and 10)
);

create table vagas (
  id uuid primary key default gen_random_uuid(),
  empresa_id uuid not null references empresas(perfil_id) on delete cascade,
  titulo text not null,
  curso_id uuid references cursos(id),
  quantidade int not null default 1,
  aberta boolean not null default true
);

-- Currículo do aluno (com autorização de envio às empresas)
create table curriculos (
  aluno_id uuid primary key references alunos(perfil_id) on delete cascade,
  objetivo text, resumo text, habilidades text, experiencias text,
  cidade text, disponibilidade text,
  autoriza_envio boolean not null default false,
  atualizado_em timestamptz not null default now()
);

-- Seleção: cada envio de currículo a uma empresa
create table envios_curriculo (
  id uuid primary key default gen_random_uuid(),
  aluno_id uuid not null references alunos(perfil_id) on delete cascade,
  empresa_id uuid not null references empresas(perfil_id) on delete cascade,
  vaga_id uuid references vagas(id),
  selecionador_id uuid references perfis(id),
  canais canal_envio[] not null default '{}',
  enviado_em timestamptz not null default now(),
  gostou boolean,                                  -- null = sem resposta
  avaliacao avaliacao not null default 'em_analise', -- apto / não apto pela empresa
  nota text,
  respondido_em timestamptz,
  unique (aluno_id, empresa_id)
);

create table pagamentos (
  id uuid primary key default gen_random_uuid(),
  empresa_id uuid not null references empresas(perfil_id),
  competencia date not null,
  valor numeric(12,2) not null,
  pago_em timestamptz,
  recibo_numero text unique,
  recibo_enviado_whatsapp timestamptz,
  unique (empresa_id, competencia)
);

create table contratos_assinaturas (
  id uuid primary key default gen_random_uuid(),
  empresa_id uuid not null references empresas(perfil_id),
  assinado_por text not null,
  assinado_em timestamptz not null default now(),
  hash_documento text,
  ip inet
);

-- ===== Segurança (RLS) =====
create or replace function papel_atual() returns papel language sql stable security definer as
$$ select papel from perfis where id = auth.uid() and acesso = 'aprovado' $$;

alter table perfis enable row level security;
alter table alunos enable row level security;
alter table empresas enable row level security;
alter table curriculos enable row level security;
alter table envios_curriculo enable row level security;
alter table pagamentos enable row level security;
alter table matriculas enable row level security;
alter table questoes enable row level security;

create index on alunos(regiao, uf);
create index on empresas(regiao, uf);

create policy perfil_proprio on perfis for select using (id = auth.uid() or papel_atual() in ('diretoria','selecionador'));
create policy aluno_proprio on alunos for all using (perfil_id = auth.uid() or papel_atual() in ('diretoria','selecionador','professor'));
create policy empresa_propria on empresas for all using (perfil_id = auth.uid() or papel_atual() in ('diretoria','selecionador'));
create policy cv_aluno on curriculos for all using (aluno_id = auth.uid());
create policy cv_selecao on curriculos for select using (autoriza_envio and papel_atual() in ('selecionador','diretoria'));
create policy envio_selecionador on envios_curriculo for all using (papel_atual() in ('selecionador','diretoria'));
create policy envio_empresa_le on envios_curriculo for select using (empresa_id = auth.uid());
create policy envio_empresa_avalia on envios_curriculo for update using (empresa_id = auth.uid());
create policy envio_aluno_le on envios_curriculo for select using (aluno_id = auth.uid());
create policy pag_empresa on pagamentos for select using (empresa_id = auth.uid() or papel_atual() = 'diretoria');
create policy pag_diretoria on pagamentos for all using (papel_atual() = 'diretoria');
create policy mat_aluno on matriculas for select using (aluno_id = auth.uid() or papel_atual() in ('diretoria','professor'));

create policy q_prof_dir on questoes for all using (papel_atual() = 'diretoria' or (papel_atual() = 'professor' and exists (select 1 from materias m where m.id = materia_id and m.professor_id = auth.uid())));
-- Alunos fazem a prova por uma função segura (a ser criada no backend), para nunca receberem o gabarito.
