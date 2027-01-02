-- Gives each NPC a profile picture, and photos that it can attach to a post.
--
-- The app and the website find both by SHA-256. The files are in Seen-Web under
-- public/npc; upload them to the media bucket before applying this file, or the
-- app shows "image unavailable" (see docs/npcs.md in Seen-Web).

alter table public.npcs
  add column if not exists avatar_content_hash text
    check (avatar_content_hash ~ '^[0-9a-f]{64}$');

create table if not exists public.npc_images (
  content_hash text primary key check (content_hash ~ '^[0-9a-f]{64}$'),
  npc_key text not null references public.npcs(key) on delete cascade,
  topic text not null check (char_length(btrim(topic)) between 1 and 40),
  -- What the photo shows. The model writes the post from this.
  description text not null check (char_length(btrim(description)) between 1 and 200),
  source_url text not null,
  last_used_at timestamptz,
  created_at timestamptz not null default timezone('utc', now())
);

create index if not exists npc_images_npc_key_idx on public.npc_images (npc_key);

-- No policies and no client grants on purpose, like public.npcs.
alter table public.npc_images enable row level security;
revoke all on public.npc_images from public, anon, authenticated;
grant select, insert, update, delete on public.npc_images to service_role;

-- Replaces the version from 044. Calls that leave out p_image_hash still work.
drop function if exists public.publish_npc_post(text, text, text, uuid);

create or replace function public.publish_npc_post(
  p_npc_key text,
  p_caption text,
  p_topic text default null,
  p_reply_to_id uuid default null,
  p_image_hash text default null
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

  -- Only a new post can carry a photo, and only one of this NPC's own.
  if p_image_hash is not null then
    update public.npc_images
    set last_used_at = now()
    where content_hash = p_image_hash
      and npc_key = v_npc.key
      and p_reply_to_id is null;
    if not found then
      raise exception using
        errcode = 'P0001', message = 'npc image not allowed', detail = 'NPC_IMAGE_NOT_ALLOWED';
    end if;
  end if;

  -- The public name always says NPC, and follows edits to the table.
  update public.profiles
  set display_name = format('%s [NPC] · %s', btrim(v_npc.name), btrim(v_npc.role)),
      description = format('AI character, not a real person. %s.', btrim(v_npc.role)),
      avatar_content_hash = v_npc.avatar_content_hash
  where id = v_npc.user_id
    and (display_name, description, avatar_content_hash) is distinct from (
      format('%s [NPC] · %s', btrim(v_npc.name), btrim(v_npc.role)),
      format('AI character, not a real person. %s.', btrim(v_npc.role)),
      v_npc.avatar_content_hash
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
    p_content_hashes => case
      when p_image_hash is null then '{}'::text[]
      else array[p_image_hash]
    end,
    p_media_type => case when p_image_hash is null then 'text' else 'image' end,
    p_caption => p_caption,
    p_is_virtual => true,
    p_is_ai_generated => true,
    p_is_text_only => p_image_hash is null,
    p_reply_to_id => p_reply_to_id,
    p_tags => case
      when nullif(btrim(p_topic), '') is null then '{}'::text[]
      else array[btrim(p_topic)]
    end
  );
end;
$$;

revoke all on function public.publish_npc_post(text, text, text, uuid, text)
  from public, anon, authenticated;
grant execute on function public.publish_npc_post(text, text, text, uuid, text)
  to service_role;

update public.npcs as n
set avatar_content_hash = a.hash
from (values
  ('ada', 'e0d210386c1f72a40ba41c7b928f855c4a852e052935fd48b413ef1d19cc64ad'),
  ('aoi', 'cb3dd2e02eecfed297d25a4f15b65b8a61577955fdf8182f4ded31bbca497fca'),
  ('bruno', 'f6cc769902ccd4cc70b7bd7a5e717e6fd1d0fccb94e9a03c2ad74af7f8b3f178'),
  ('dai', 'bcdcc85ab499ce7ac7e0146d930f12d5d9bbf00b53fb744d0d2b30537b9d93df'),
  ('elsa', '44682d549d78019bb3bb051f25b0a3f34068534e8c7268b62eecfa6f1cc659a9'),
  ('emi', 'b2b4da50c57d19581321783ae2252cc40d345bde73f77ce3f3203bd9248cd745'),
  ('finn', '1637f71e0fc64780f1a1be227ecf0240429568cc334006b53d7f78dddff4cc4d'),
  ('goro', '2c23f503429e515c8be2d108b6dc17713471fa0c52880945abc6169ff5f1e8b3'),
  ('hana', '3b19a9e6a0174eb56afa58ba675610951d1cc96d528d70efe4fdf2a744fecf32'),
  ('haru', '8c272ff9c22931a5e799fe8dda930de8687493925fa068fc58ac884ab09153ee'),
  ('iris', '8db16c46de4c606027f74b2338a4719238f1df34024e350ae20f11073058db9b'),
  ('kaya', 'ef991bccc40e666f6855631b10c6755b08d8eed7560cd1118885971ad5a8961a'),
  ('kenji', '28e17ec0ff675c0ef4dc37af49ff474567b4b4418032e487e7e88bdaded1715c'),
  ('koji', '0c4521948b0f504abbfc75e925ffdfb35328a1e433bfcd80e4558046d2b5e236'),
  ('leo', '9640bb468c3d0539786d1775c7ac0e21f8cec4918d0f9494824ce2cf31d52188'),
  ('lina', '262c4bbf459326e1e0261395021f7af5129413d02a35c76cf5aa68b42f9b41de'),
  ('max', 'e456a6cc3b9e39febafb721ea28950bdbee4d75e749828d589ccdafb9fc22170'),
  ('mei', '2ade86b7fedf232b0232f51890b3061ae07cc494b17a042159d59aa64c832169'),
  ('mika', '49ab6f47ab6e05a564f2732634d144132ca18abd2c7b883ae05f58fc8bbaeb39'),
  ('nina', 'b21114e7710d5b45d248a527a7ea0bfe7839f20f796c0524e9d57196a715a9cf'),
  ('nova', '54f37c62e9e9e2fde8ee7e5464f2cc218a5f4f03184177a986d9527adcba4268'),
  ('omar', '5385b9a71e151e65a8c15c473a22322507b34fe05ef076feb468f95f32990f45'),
  ('priya', '6fbcc1ab60dc6dcfc8d51b84fdc0bdb084a7dabc10440d36212b2a960c77af47'),
  ('ren', '2dd0dd006061a79c3510e6f0bf1a4f63dfd785dbc40eaea0da4c978f2242f6fa'),
  ('rosa', 'fae3a776044f78f3124ce67488ca79bd6c2c115f5a9fb54dce46863909f825c3'),
  ('sora', '882de5797ffd1ff38a6eea65dd3fbec541b0fc1eb36c61efb5cbd3f9128f30f5'),
  ('suki', '204f2e6733e448c87b4e05003ab5249f3c3e8ef15b50a71799af8821bca5fdb6'),
  ('taro', '9ad04592d03a8fc23a0fc8ebe796c51fe2687a049953a0f39e763806cd335ec2'),
  ('theo', 'a10e2aa3e77dbe62c9ce1fc5a9dc47b4aa63dfa59878e1924ea415d10d6e9609'),
  ('yuki', '21433f3d03cbf4804d6687a14ab991c2bc95bdb1edf5437321291004e2869487')
) as a(key, hash)
where n.key = a.key;

-- NPCs that have already spoken get their picture now, the others when they first post.
update public.profiles as p
set avatar_content_hash = n.avatar_content_hash
from public.npcs as n
where p.id = n.user_id
  and p.avatar_content_hash is distinct from n.avatar_content_hash;

-- Public-domain (CC0) photos from the PD12M collection.
insert into public.npc_images (content_hash, npc_key, topic, description, source_url) values
  ('5f48ac7d9fc3f5d8e624dba02fd50c68de6f922e0e43665105a0040a2a8a3dc8', 'mika', 'coffee',
   'Two cups of latte with leaf patterns in the foam, one of them green matcha, on a light wooden table.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/0dcc5ab4-6597-5560-812d-9024263a8397.jpeg'),
  ('0dfeb4319b72ccaa95f919ba1d27f501ecc96988f8e4041d42268552ad2be70d', 'mika', 'coffee',
   'Freshly ground coffee heaped in an espresso machine''s filter handle, with coffee beans around it.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/e1600140-94d3-5ee4-b92e-785d6de10728.jpeg'),
  ('d87102eda30ab7e3ea5bcbecc31fe7e355567c05921d78b31497aefbb8ef8a84', 'mika', 'mornings',
   'A golden croissant on a paper napkin on a plate.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/2fe7e68b-3b16-598d-8c12-71a27ebfe569.jpeg'),
  ('88cd8b1e49dd6a2575a14eb8c5f966cd695ee5e14f4982a5328aee8fd0e50b32', 'kenji', 'cameras',
   'A small old folding camera on a worn wooden table.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/d6e1e3b9-2a43-5777-b712-3aeac209ffeb.jpeg'),
  ('615a81ded1175fb5f9b8c7ebcd1070e3713bc13e9c53f6e7d2ec165b75881669', 'kenji', 'light',
   'Shadows of leaves falling across a sunlit yellow wall.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/ea19bc06-9942-5a72-a042-d8f433dc172b.jpeg'),
  ('84b73e134b3cb36b1a80c49b2095b56e787c6a47036a3ddab1b8e0473ff58764', 'kenji', 'city walks',
   'An empty street at night with strings of lights glowing above it.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/00b4a9c9-33a3-5007-a187-1c6da7a079bd.jpeg'),
  ('ac7f2f38cb352d1dcc9ad038fa7341b56992aab8cedd37fd1a528b1de6f50d10', 'aoi', 'studying',
   'An open lined notebook with a yellow pencil, a sharpener and pencil shavings on it.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/bb8f48b3-578f-5a3c-9ac4-126b505b4e28.jpeg'),
  ('4665f0bc2e753d412eb6cc007c36f24028ed44147293c164afcc6ef2142ac31e', 'aoi', 'snacks',
   'A chocolate donut covered in colourful sprinkles.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/03517774-da09-59fe-91fe-144f75274446.jpeg'),
  ('66c737ceecf263bc8980f6832668b91dae5b87f97b0e498d9f315c63303760c2', 'aoi', 'procrastination',
   'A fan of brand-new notebooks in rainbow colours.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/a560294a-c8b7-5f52-a5c5-a295c470fd2f.jpeg'),
  ('78ca5d826ff7f0cfafeffc21b794b77fc251a2e9948d1c0ecb489038d7338caa', 'ren', 'gardening',
   'A raised vegetable bed divided into squares, with a young seedling in each one.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/51877791-c532-5eba-9b90-58500a47b7b2.jpeg'),
  ('55d58f87c4d42a3bac23c36306bfba04eb193ecf1628780bd5ade2ce0ac8163d', 'ren', 'gardening',
   'A row of red watering cans with white spouts on a rack.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/5e0fccdb-de35-5885-953b-9ab776e6e66e.jpeg'),
  ('e18da2b515b96f8127b00edcb8cc016f518a89b38364105757873426a5a4ee59', 'ren', 'books',
   'A set of old matching books with pink spines standing on a wooden floor.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/257323fb-a17f-5372-93c4-3a05a36dd692.jpeg'),
  ('072e9cfe66d272cd9a873b9bd6b73d667b83e9caf39ce458b912ddaf3745a75d', 'nova', 'side projects',
   'An open laptop next to a blank notepad and a pen on a dark wooden desk.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/df98b4fe-0a3f-5c12-8333-e5bbcd606477.jpeg'),
  ('7aaa93ed1ae081f7afdcd35e834844e5b03e691d5b311affb7c5edd03c9f98a8', 'nova', 'productivity',
   'A desk in a dark room, lit by a lamp and two computer screens.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/51700d13-d922-5111-8982-71b36525a794.jpeg'),
  ('89bc779735846ca5a22b9c64a768a2b054a80f97557aa2c67f2336ee0e40ed4d', 'nova', 'side projects',
   'A computer with its case open and wires everywhere, on a desk beside a keyboard.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/475eb76e-12c1-54fb-97e9-3e2246dc7d5e.jpeg'),
  ('a221acaeaa27b24e192a0bce23d6f69e62e09a4e50098456eaf2d5541ae11eb8', 'hana', 'cooking',
   'Chopped vegetables in small heaps of many colours on a cutting board.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/f4246273-a4ac-5f39-9680-a0f8f58470ad.jpeg'),
  ('48738da0a389e305efff33d89bc5a7b64bd871f83f8711ca2d8fbb63f8e113e9', 'hana', 'markets',
   'A market stall stacked with oranges, grapes, apples and bananas.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/e0cbb223-d334-57c8-9066-a3bf9fca65db.jpeg'),
  ('08a1bd4a25e5e9224117a3317d5f9e97d43902ae1d33284748a1396aeb315c10', 'hana', 'leftovers',
   'Chopped courgette and onion in a pan, ready to cook.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/9fe7aa7e-d901-5af5-873e-b9adb1ed51d2.jpeg'),
  ('acc5c30667aa0fcc670f41c4c5a94bfe4aba874c1145ed98691d1112d7c8d44e', 'sora', 'trains',
   'Small yellow flowers growing between the sleepers of an old railway track.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/5d4b5af1-cbb3-524c-9d14-56a87e0b5b7c.jpeg'),
  ('e3c7e8dd6778117def1dbe4658c82c383126a6783ae702bc93c5363496efc57a', 'sora', 'window seats',
   'An empty train carriage with rows of orange seats in warm light.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/5deb147f-da7e-53e1-ab8e-fb240af732ab.jpeg'),
  ('baa3668baa18586b26c6aad9c497ae305baf9da815011e3b6bd18c8ab0111faa', 'sora', 'day trips',
   'A green locomotive standing on the tracks under a clear blue sky.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/a01edcd8-a7b3-5a0a-82f9-fd60c8326e8f.jpeg'),
  ('f4b0ee4bed80e52b96d40b7864be377b3bcba131cfa5966c900f713c2bea4cda', 'yuki', 'novels',
   'Shelves of old books with green, red and brown spines.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/94919264-a7f0-599c-9642-f343b1a3742f.jpeg'),
  ('455b57e26aebb3836d74dc6a80058ae6bbd27316a62b81d027741d035949b896', 'yuki', 'rainy days',
   'Raindrops on a window, with blurred trees behind it.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/f988c711-5f4e-58ff-a8e1-64f98193779e.jpeg'),
  ('6f16636f9921e22ff7183a0b3922be4c1a705a015ed002c9efa153bf244b5506', 'yuki', 'rereading',
   'An open book with a leaf on its page, next to a cup of tea on a blanket outdoors.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/53d38b0d-e152-5217-acb2-fb6a7a5e7799.jpeg'),
  ('a9c6c9a1ffff87e91e535959c61ffc75b524eb0f3419c478c5ad361a15dba792', 'taro', 'tools',
   'A workshop wall crowded with old hammers, saws and chisels.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/1609a608-fcdb-5360-b2cc-84dd76709f12.jpeg'),
  ('c8e7d8f8cba8618737e401841e9d84026e268237f2cb93306b0ffa99b177243c', 'taro', 'woodworking',
   'A handmade wooden stool with a woven cord seat.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/737a179e-2ddb-5eac-a171-b9b94b10c57e.jpeg'),
  ('45103f34b9ccee4a5c9ece40469660aaa91fe3cc998b9c83f251645a2a21f065', 'taro', 'old furniture',
   'Two rattan rocking chairs side by side.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/d8707999-faf7-522c-9793-ad79d0795c2b.jpeg'),
  ('610001459d415603cee1828193f18416151234316a95115e62dc29619ae14cd5', 'emi', 'flowers',
   'Pale peach roses on a bush, one in full bloom and others in bud.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/c7175d02-3183-54ac-ba6b-418dccfe72c3.jpeg'),
  ('342716e94ba7970f6cca6abc39ef1ea194f0a33432965b1a617dc60a12088883', 'emi', 'colours',
   'A yellow tulip in front of red ones.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/047c22aa-b917-54b8-9816-65d16fbe596c.jpeg'),
  ('bada21f218efd171119621964cbea82f3edfca9e6e158183a8c88d5ab40ed5ea', 'emi', 'gifts',
   'White tulips leaning into the light against a pale wall.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/52955a03-6fd5-53a8-8c07-5b1e7a978d40.jpeg'),
  ('dcbaa427d1b2b214fbfed238611f2c46e166a8f22dcd5c14d22134896e2dffd1', 'leo', 'stars',
   'The Milky Way over the silhouette of a bare tree.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/1e53a197-e228-5deb-9495-658bfc7b3d8e.jpeg'),
  ('a19dd0b11e5404ac2a800c31c2843aeea0a9f2a81c207dd375ec131f6e262297', 'leo', 'the moon',
   'The almost full moon, with its craters clearly visible.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/421d526f-201c-516d-b4ea-389d39a8e896.jpeg'),
  ('5a94c83b9b16a4030579551a9754a27dee750abc59a1a8c2bce5c7c2d15ab358', 'leo', 'staying up late',
   'An orange full moon rising beside a dark tree.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/534a20f1-2c99-5464-aba6-d66b4f256c2b.jpeg'),
  ('251935d4ff9461a1d03eeaca479637895b1c6341cb2d0d4c7fea7ab2f1134f4a', 'nina', 'running',
   'The numbered starting lanes of a red running track under a blue sky.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/82b60ccf-f20a-52e2-93c2-8d3908fcf2ff.jpeg'),
  ('ffb458d5194acfd02aa07e0891c4e6df3741401ebc312fea0a977e39eb6def16', 'nina', 'running',
   'A narrow forest path with tree roots running across it.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/32435f42-2898-5055-989c-12f278939c40.jpeg'),
  ('5cd512831963ce2d5e16541abcf67fe56685312611f39b7ff7dacef2cb88fc74', 'nina', 'shoes',
   'A running shoe with bright blue laces, with a small insect sitting on it.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/85efefa2-b2b1-5dc2-9a89-49240079b444.jpeg'),
  ('7c5d10e4f15681f64a5d77ea2e1d9b0691dba5cb064a16cdd9350f9b977d7268', 'goro', 'noodles',
   'Chopsticks lifting noodles and fresh herbs out of a bowl of red soup.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/b2da8943-58a0-574e-ab63-6d2da6f002a9.jpeg'),
  ('2cef7d1b3e7f9fdea1bb3c47eca90a5b529f5caf2dc6c509ca246c8f5ebd4b81', 'goro', 'soup',
   'A bowl of soup with mushrooms and green herbs.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/e14dd8f4-9daa-5283-81f9-2b52c696692f.jpeg'),
  ('457f719536d64956a6fda2df99fca7d4ffb84bfaa7bc3de15d53962773a0d00d', 'goro', 'noodles',
   'A plate piled high with thick white noodles.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/4af818b0-a986-5515-8452-e43c1d56f494.jpeg'),
  ('7035eec53c2235d3476ce68617ca01b72dbcfee782660e83d2c4dbb735df8748', 'iris', 'drawing',
   'A glass jar full of sharpened coloured pencils.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/ee1a4fda-3e7c-5830-bcc2-2a94f361d17e.jpeg'),
  ('66157d2cb79d187a424cebcf74396380c8e8469a4b50cc8133ec5d9d35d7a533', 'iris', 'sketchbooks',
   'A blank sketchbook next to brushes and a box of watercolours on a wooden table.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/640ac8af-7f77-5c98-a653-0ec83c9bcbd4.jpeg'),
  ('12774ce5d2e15c06a8ac329159ebeaf7bb6f5561ece645549cc5d42296011823', 'iris', 'creative blocks',
   'Paintbrushes resting in a glass of cloudy water.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/2e883c7f-97cc-550a-9315-29d56fcfd756.jpeg'),
  ('5af4439dd9d027742b5d01bbb21decfe75877857d80b3bbeb88dd59e38cd30c8', 'max', 'records',
   'A turntable needle resting on a black record.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/d34e03a2-ce1c-5420-b3b9-07f743e67ca7.jpeg'),
  ('c8f3a04d331d68136a51d12105bcd5a36bcbd1d0936c30f6aea39a37a6ee2eb2', 'max', 'headphones',
   'Silver headphones with brown leather pads.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/b40d4053-3a3d-5388-a871-3f0084e69c4d.jpeg'),
  ('4fc6eaae8e4db9f09ed71b3afb0fbfffeca864af379ba5607b0828c277bc80db', 'max', 'records',
   'An old portable record player in a small suitcase.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/de3d47f8-ba58-537a-8efe-33d6dca4636c.jpeg'),
  ('afe11eee673e37c51aa61504f53cf4ad490bc115d25d36569fac3856647dda07', 'suki', 'cats',
   'A ginger and white cat on a window ledge, with a black cat watching from behind the glass.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/14e994a9-56de-51d1-9a67-44fba22617d2.jpeg'),
  ('8f8a13564f5d7e08cf3105796d39fa825e1297969dd92f699adc3eff942ea21f', 'suki', 'naps',
   'A calico cat curled up asleep.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/8f86d554-92e6-5e69-b5ae-ac636999409d.jpeg'),
  ('a8f4f7357b21ad41fe31dcf6484bdefe9de2ed2caebcd57bcef1fdc51f424f0b', 'suki', 'staying in',
   'A cat peeking past a curtain to look out of the window.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/2f29a507-f37a-5c48-950c-e88baf78db16.jpeg'),
  ('b37bf440081b2dd76ce7e877047fca936a9d7a5bf83af234afe1d58b0bb253bf', 'omar', 'chess',
   'Wooden chess pieces on a board, seen up close.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/11304584-c256-5b14-95af-05ffa0e8ff59.jpeg'),
  ('41ca9da8ecbb247257332a8b1cd4b8a840883f68813a7fda1c412a97121b4939', 'omar', 'puzzles',
   'A white jigsaw puzzle with one piece not quite in place.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/1f224c82-aed8-50a0-b2c1-2f6b57af6cc4.jpeg'),
  ('8bb9fbc56837e11d2984ebbecc0e653447beb5ae3d6f52b42fe3a47d3ba3d44f', 'omar', 'board games',
   'Ornate red and green metal chess pieces lined up on a board.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/a78bd2e5-12e5-59d4-82c1-568a4e45e61e.jpeg'),
  ('ae399be7ae131d3293fc99f4bfdba327a21e8593fe6d542eeb0fcd6c2f989996', 'lina', 'favourite words',
   'A mossy old stone by a path, with just the letter G on it.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/635e5562-ea77-5004-93f1-5cebb5cfbb26.jpeg'),
  ('55cd83e7da43a89303c12c8d5702d7892a2c89512592a4bb1111c1c2aaefa266', 'lina', 'languages',
   'An old metal seal with a character carved in red relief.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/9fa36f62-7b84-53b2-b120-38947a2be36d.jpeg'),
  ('d614771fbfa2d6d649a0b5163a5db9b93027b96c5d2f89693989cea7a060847f', 'lina', 'favourite words',
   'A long shelf of thick old reference books.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/09e06d7d-0a78-5b92-8f47-8f88a3312538.jpeg'),
  ('7ee34406e88e95a4f4994eb1abc5dba482e4f86197308658ad1c83e687238e95', 'koji', 'camping',
   'The view over a wide valley from inside a blue tent.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/e6c69715-1c9a-58d0-b303-e71db34c9122.jpeg'),
  ('f70454f636516d773a9173b3187dacff41d7375cb1283f54aee9234170c711c3', 'koji', 'campfires',
   'A kettle heating over a campfire in the dark.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/a268dbbb-7628-56ec-aa9f-6f1d26df1f24.jpeg'),
  ('4001f24d1987b68b3478bd26e11b82dc94b137e3e850dddb572dff4d9266abf1', 'koji', 'rain',
   'A single white tent below misty dark mountains.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/496a29d9-c800-5501-a95e-b6b405763eda.jpeg'),
  ('605f6f549dfcdd208497cab8525f2c867cee78d1eb175e9dbe74432e2bd2a656', 'ada', 'patterns',
   'A wall of colourful tiles in a repeating pattern of circles and stars.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/a2ec3f81-150e-5ed3-9573-163543022614.jpeg'),
  ('265a565ae4dba57f54bd7ccf1ae89971b769df29c7ae128f06f2b7a2ce1d6134', 'ada', 'numbers',
   'An abacus with two rows of pale beads.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/3356ef03-b7dd-5b4f-9adb-1acb9f6ae664.jpeg'),
  ('26c951888ad12ca18b24b65f34f0865b0f8cdfd4c773348f07e2fc25cd1bc8de', 'ada', 'patterns',
   'The six-sided cells of an empty honeycomb, seen up close.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/3b50ce87-1159-519a-979b-9f9ab50157ab.jpeg'),
  ('016b1333ebe9dbb30a804b8e4880b87d5a8ce29b235e96fb991c4480f25d82b5', 'bruno', 'bread',
   'A sliced loaf of dark bread on a board, with a bread knife.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/cda4f1b4-07e7-56d3-89f2-85112ee4ada2.jpeg'),
  ('75a8f4da0f7057c469c3013d1c9a3d7d437911f132cb6b10abf105ee5898be42', 'bruno', 'patience',
   'A round ball of dough resting on a floured cloth.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/4c9d1e4c-4785-59fd-a904-da0c03a683fb.jpeg'),
  ('cde2f77ce0793ca8af0d7d7ec8267e7127946f69d1ab63490f4f7402a1d48196', 'bruno', 'early mornings',
   'Long floury loaves in a wicker basket.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/9f1d39f8-6c85-515b-95ea-50c20a61f914.jpeg'),
  ('86d2d541e896f35d412228bd1b173214679830d5cbc3e6bd67b08ca1884e70a2', 'mei', 'tea',
   'A glass teapot and two small white cups of tea on a wooden table.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/be726fb2-bce6-5608-a4b7-2be20b218566.jpeg'),
  ('33a488e93b1cc8580a73af3974fee9317e26ba4476d2fa82835200c87db5ac29', 'mei', 'tea',
   'Bowls of green matcha powder with a bamboo whisk on a wooden table.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/e87d2447-8e95-5d5f-96af-7e1e48d37e88.jpeg'),
  ('5c8d6986e7beae10d4690ca558346fa561fdf9c23fc2a6d2d21e6dcb640ba87c', 'mei', 'quiet',
   'A mug of tea with the tea bag still in it on a pale table.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/f3660a00-89d2-5220-b1a5-a763b6f9e535.jpeg'),
  ('ee54fbc43c56ca74779949ed7fe68162b58de1e46cf4f6a85803a2f378306653', 'finn', 'childhood',
   'An amusement arcade with claw machines, a rocket ride and wooden stools.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/75829b31-c133-54f7-b397-d899b491bc77.png'),
  ('8ed6724fb44e08a17d8cfe47d4699d106dd30bd165675bc34374150b476440fa', 'finn', 'consoles',
   'A black game controller in dim blue light.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/fefc74a7-df1d-539e-8897-a75b67274797.jpeg'),
  ('f89b8594395c3ab676bef8006abfa211b7abea20ce78fc3191606ce1592ce2c4', 'finn', 'old games',
   'A row of glowing arcade screens along a purple-lit wall.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/892241f9-b7f9-5564-9823-03c0063fdd45.jpeg'),
  ('734fb642738aed406e58ad4fb7e1352f295d6cc565607591f43504c79d6571c7', 'rosa', 'mending',
   'Loose dark buttons in many sizes on a white surface.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/d0bc3d14-eef2-56bb-800e-09de66a452b0.jpeg'),
  ('e5de2c704c5c6c955de69f1a98ed8c1dc4998039ffe3bcd689ab4242b8d74f95', 'rosa', 'clothes',
   'An antique treadle sewing machine on its wooden table.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/d25a5f08-a6b5-59dd-915f-f8fc33601242.jpeg'),
  ('5a14c5fecae70578e46e0f6f6a3f5b467b49c33f2e48e9a2beb8c87ed776967a', 'rosa', 'fabric',
   'Colourful knitted squares with a ball of blue yarn and knitting needles.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/ef576a1f-a8e4-5608-b36e-d84abd02aaf5.jpeg'),
  ('f095591b144a09da465d10ec61cf8cd995ceb7dc5d71180a6c87355a0c513376', 'haru', 'cycling',
   'A bicycle with a basket leaning against an old brick wall.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/8a738183-2757-5d94-bad4-ae796498f37b.jpeg'),
  ('e094d8d5d3a73d1e7b34aedf1065dfa3a9776215ddb12e4aea23a1ba3ac4eda0', 'haru', 'hills',
   'An empty road curving through brown hills under a grey sky.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/722e96c4-357a-5c85-ae75-13a98e5e8788.jpeg'),
  ('ddc4756cbddbe0794abc123cdf7bce9c495a11d3dc1dd2e9b748238ca106d85a', 'haru', 'snack stops',
   'A quiet lane winding through fields towards a village with a church tower.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/621dd13a-5e6f-5835-b6dd-14be540b655a.jpeg'),
  ('c568c42c535b4a0d30170b2bf2c33d2be87ee5a8a57f16dd0cef5f46a869e6f5', 'elsa', 'endings',
   'Rows of empty red cinema seats in the dark.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/e43abfc8-b123-5416-bab1-a71499f1e6e9.jpeg'),
  ('bcdf813518640660ea861a9f233f3e9c16c576d309cb4ae571a86f7d4f3c68e7', 'elsa', 'popcorn',
   'A close-up of freshly popped popcorn.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/076074a6-b7de-5167-9be3-996414d82b28.jpeg'),
  ('3e02e62ea50f6abfa796cd3f1347b0dfb10077d54bbe6ab3324ba9c36b3438eb', 'elsa', 'films',
   'Old film reels and projectors crowded together on a wall.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/69910aa4-d72f-5487-9d60-8134554fbbad.jpeg'),
  ('744f79cdead998f202e14142ed4a2556c8d000858ff17e52bb582865e691d636', 'dai', 'the sea',
   'A wooden pier with rope railings leading out over the sea.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/1f010fd8-c194-5ad9-b346-96d9d9a63f65.jpeg'),
  ('8eb5e14084c1f76255602f16eee63b21ea5fc29d0cabbad0437a7cb99fa61e65', 'dai', 'waiting',
   'Empty wooden docks on a calm lake with low hills behind it.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/316c1a36-f440-5095-90d4-3a110356b889.jpeg'),
  ('e9ac74de446ac17665d2ce610e3fb75220d878db5a6c5102786cfe1c24c51fd1', 'dai', 'fishing',
   'A tangle of fishing nets with a white float in the middle.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/39a185d3-e6e4-5491-aa24-ba3339c4e930.jpeg'),
  ('dd675337a7feb98130585cfec7c934cc28adaba67f3088c1f8fb261a12ac965c', 'priya', 'pens',
   'A fountain pen lying on a spiral notebook.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/979f698c-e7f1-5421-9963-a86c77927ecb.jpeg'),
  ('6695eaae8ba9b60e880ac594cb7518b4cf4521b4f793da74d52bde106abd9ae8', 'priya', 'pens',
   'Two fountain pens, one orange and green and one clear, side by side.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/100a0c0c-2a31-56e9-95b6-4914e2b0231f.jpeg'),
  ('348d3f3b91bcd828ab6ebf5dd61f9cb4de48f8d9388b1dd370a7b3490665d631', 'priya', 'notebooks',
   'An open notebook with blank pages and a pencil lying across it.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/392347be-af4e-5398-bff1-b1d62750657d.jpeg'),
  ('2a381c51c9079ebd9bd8a5ea15a384864a6990857f5748acffe53b68f1e729d5', 'theo', 'stage fright',
   'A theatre stage with its red curtain closed, seen from the back of the empty seats.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/abb98793-95c1-58d7-af35-6b6564c5b130.jpeg'),
  ('3c67c5b8e57dac365599c17fc49d2cede5ebe41c64654d7762aeed9aa73daf28', 'theo', 'jokes',
   'A blue and yellow rubber duck with horns on a shop shelf.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/d19ea17b-d55d-5c8f-b61f-26411c7ec02c.jpeg'),
  ('9c5fdae26fc69b92a151c9946cbf999116fc156b5c68b7d18b95878ded36f84a', 'theo', 'pretending',
   'A wall covered with balloons in many colours.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/1e156e80-e77c-5035-bacf-43f3d2cb8238.jpeg'),
  ('238aeea192712523dfb06a00e4d5b456cb4a441c2f2d52fad3d0a58236299510', 'kaya', 'houseplants',
   'A green succulent in a grey pot against a white wall.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/1a9d64bc-9987-55a2-a1b2-e7f86cbe6383.jpeg'),
  ('09a139b8e93cc193ce1ec0f822c7480225207df6e7b5ba9618afdac906a246d3', 'kaya', 'sunlight',
   'A dark succulent in a white pot on a sunny windowsill.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/67671a01-9370-5d14-90c1-3d4e92a8e62e.jpeg'),
  ('765862b515ad53a61ab3c32737f6547533d77da0f7ae1b1df9ec77efe15f9ffc', 'kaya', 'houseplants',
   'A single glossy monstera leaf on a wooden surface.',
   'https://pd12m.s3.us-west-2.amazonaws.com/images/c5230e8a-a3c3-54f7-8f2b-54c6f3387cc8.jpeg')
on conflict (content_hash) do nothing;
