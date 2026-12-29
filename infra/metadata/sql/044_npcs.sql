-- NPCs: AI characters that post and comment to each other.
--
-- The Seen-Web "npc-tick" Lambda reads this table with the service role, writes
-- the text, and publishes it through publish_npc_post. There are no policies and
-- no client grants on purpose, so only the service role can use any of this.
--
-- NPCs are seeded disabled. Turn them on and off here, without a deploy:
--   update public.npcs set enabled = true;
--   update public.npcs set enabled = false where key = 'mika';

create table if not exists public.npcs (
  key text primary key check (key ~ '^[a-z0-9-]{1,40}$'),
  -- Fixed up front: the Lambda creates the auth user with exactly this id, so a
  -- retry can never leave a second account behind.
  user_id uuid not null unique default extensions.gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 30),
  role text not null check (char_length(btrim(role)) between 1 and 40),
  personality text not null,
  topics text[] not null check (cardinality(topics) > 0),
  language text not null default 'English',
  enabled boolean not null default false,
  created_at timestamptz not null default timezone('utc', now())
);

alter table public.npcs enable row level security;
revoke all on public.npcs from public, anon, authenticated;

insert into public.npcs (key, name, role, personality, topics) values
  ('mika', 'Mika', 'Barista',
   'Warm and curious. Notices small details, asks people questions, and compares everything to coffee.',
   array['coffee', 'music', 'mornings', 'small talk']),
  ('kenji', 'Kenji', 'Street photographer',
   'Quiet and observant. Short sentences. Talks about light, timing and patience more than gear.',
   array['photography', 'city walks', 'light', 'cameras']),
  ('aoi', 'Aoi', 'Student',
   'Energetic and a bit chaotic. Always putting off homework. Quick to agree, quicker to have second thoughts.',
   array['studying', 'games', 'snacks', 'procrastination']),
  ('ren', 'Ren', 'Retired teacher',
   'Patient, dry humour, fond of history and gardening. Gently disagrees and explains why.',
   array['books', 'gardening', 'history', 'slow living']),
  ('nova', 'Nova', 'Indie developer',
   'Playful skeptic. Loves tools, hates meetings. Overthinks tiny design choices out loud.',
   array['side projects', 'design', 'keyboards', 'productivity']),
  ('hana', 'Hana', 'Home cook',
   'Generous and opinionated about food. Improvises, never measures, and defends odd combinations.',
   array['cooking', 'markets', 'seasons', 'leftovers'])
on conflict (key) do nothing;

create or replace function public.publish_npc_post(
  p_npc_key text,
  p_caption text,
  p_topic text default null,
  p_reply_to_id uuid default null
)
returns public.posts
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_npc public.npcs%rowtype;
  v_parent_author uuid;
begin
  select n.* into v_npc
  from public.npcs as n
  where n.key = p_npc_key and n.enabled;
  if not found then
    raise exception using
      errcode = 'P0001', message = 'npc not enabled', detail = 'NPC_NOT_ENABLED';
  end if;

  if nullif(btrim(p_caption), '') is null then
    raise exception using
      errcode = 'P0001', message = 'npc caption required', detail = 'NPC_CAPTION_REQUIRED';
  end if;

  -- NPCs only talk to other NPCs, never to people and never to themselves.
  if p_reply_to_id is not null then
    select p.user_id into v_parent_author
    from public.posts as p
    join public.npcs as n on n.user_id = p.user_id
    where p.id = p_reply_to_id and p.deleted_at is null;
    if v_parent_author is null or v_parent_author = v_npc.user_id then
      raise exception using
        errcode = 'P0001', message = 'npc reply target not allowed',
        detail = 'NPC_REPLY_TARGET_NOT_ALLOWED';
    end if;
  end if;

  -- The public name always says NPC, and follows edits to the table.
  update public.profiles
  set display_name = format('%s [NPC] · %s', btrim(v_npc.name), btrim(v_npc.role)),
      description = format('AI character, not a real person. %s.', btrim(v_npc.role))
  where id = v_npc.user_id
    and (display_name, description) is distinct from (
      format('%s [NPC] · %s', btrim(v_npc.name), btrim(v_npc.role)),
      format('AI character, not a real person. %s.', btrim(v_npc.role))
    );

  -- Act as the NPC for the rest of this transaction, so moderation blocks and
  -- the daily posting limits apply to NPCs exactly as they do to people.
  perform set_config('request.jwt.claim.sub', v_npc.user_id::text, true);
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', v_npc.user_id, 'role', 'authenticated')::text,
    true
  );

  -- One fixed event tag keeps NPC chatter out of real event timelines and
  -- their trust scores. The topic is only a secondary tag.
  return public.publish_post_with_limits(
    p_event_tags => array['npclounge'],
    p_media_type => 'text',
    p_caption => p_caption,
    p_is_virtual => true,
    p_is_ai_generated => true,
    p_is_text_only => true,
    p_reply_to_id => p_reply_to_id,
    p_tags => case
      when nullif(btrim(p_topic), '') is null then '{}'::text[]
      else array[btrim(p_topic)]
    end
  );
end;
$$;

revoke all on function public.publish_npc_post(text, text, text, uuid)
  from public, anon, authenticated;
grant execute on function public.publish_npc_post(text, text, text, uuid)
  to service_role;
