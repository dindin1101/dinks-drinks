const fs=require('node:fs'),assert=require('node:assert/strict');
const {PGlite}=require(process.env.PGLITE_MODULE||'@electric-sql/pglite');
(async()=>{
 const db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;create schema storage;
 create table auth.users(id uuid,email text,email_confirmed_at timestamptz);
 create function auth.uid() returns uuid language sql as $$select nullif(current_setting('test.uid',true),'')::uuid$$;
 create function auth.jwt() returns jsonb language sql as $$select '{"app_metadata":{"provider":"google"}}'::jsonb$$;
 create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
 create table storage.objects(id uuid,bucket_id text,metadata jsonb);`);
 await db.exec(fs.readFileSync('supabase/schema.sql','utf8'));
 const pending=fs.readFileSync('supabase/updates/20261103_pending_after_complete.sql','utf8');
 await db.exec(pending);await db.exec(pending);
 const a='11111111-1111-4111-8111-111111111111',b='22222222-2222-4222-8222-222222222222';
 await db.query('insert into auth.users values($1,$3,now()),($2,$3,now())',[a,b,'test@example.com']);
 const date=(await db.query("select ((now() at time zone 'Asia/Manila')::date+30)::text as d")).rows[0].d;
 const choose=async uid=>db.query("select set_config('test.uid',$1,false)",[uid]);
 const reserve=async(slots=[{court:1,hour:16}],pax=0,type='court',start=16,end=17)=> (await db.query('select public.reserve_payment_hold($1,$2,$3,$4,$5,$6) as h',[date,type,JSON.stringify(slots),start,end,pax])).rows[0].h;
 await choose(a);const first=await reserve();assert(first.id);assert(Date.parse(first.expires_at)-Date.parse(first.server_now)<=180000);assert(Date.parse(first.expires_at)-Date.parse(first.server_now)>179000);
 assert.equal((await db.query('select public.my_payment_hold() as h')).rows[0].h.id,first.id);
 const retry=await reserve();assert.equal(retry.id,first.id);assert.equal(retry.expires_at,first.expires_at);
 await assert.rejects(()=>reserve([{court:3,hour:16}]),e=>e.message.includes('ACTIVE_HOLD_EXISTS'));
 await choose(b);await assert.rejects(()=>reserve(),e=>e.message.includes('TEMPORARILY_HELD'));
 await db.query('select public.release_payment_hold($1)',[first.id]);
 await assert.rejects(()=>reserve(),e=>e.message.includes('TEMPORARILY_HELD'));
 const visible=(await db.query('select * from public.payment_hold_availability($1)',[date])).rows;
 assert.equal(visible.length,1);assert(!JSON.stringify(visible).includes(a));assert(!JSON.stringify(visible).includes(first.id));
 await assert.rejects(()=>reserve([{court:1,hour:23}],0,'court',23,24),e=>e.message.includes('BOOKING_INVALID'));
 // New owner-approved extension is applied after the historical pending bundle.
 const extension=fs.readFileSync('supabase/updates/20261103_rental_until_midnight.sql','utf8');
 await db.exec(extension);await db.exec(extension);
 for(const day of ['2026-12-01','2026-12-08']) {
  const cfg=(await db.query('select public.booking_config_for_date($1) as c',[day])).rows[0].c;
  assert.equal(Number(cfg.court_close_hour),24);assert.equal(Number(cfg.close_hour),23);
 }
 const late=await reserve([{court:1,hour:23}],0,'court',23,24);assert(late.id);
 await db.query('select public.release_payment_hold($1)',[late.id]);
 await assert.rejects(()=>reserve([{court:1,hour:24}],0,'court',24,25),e=>e.message.includes('BOOKING_INVALID'));

 // Authenticated clients cannot edit the private hold table.
 await db.exec('set role authenticated');await assert.rejects(()=>db.query('select * from public.booking_payment_holds'));await db.exec('reset role');
 let seq=0;
 async function book(hold,uid=b,extra={}){
 const row={id:crypto.randomUUID(),created_at:new Date().toISOString(),booking_ref:'DND-HOLD'+(++seq),customer_name:'Test Customer',mobile:'09171234567',booking_type:'court',date,court_number:1,start_hour:16,end_hour:17,slots:[{court:1,hour:16}],pax:2,rent_paddle:false,paddle_qty:0,court_amount:250,paddle_amount:0,total_amount:250,payment_method:'counter',status:'pending',payment_hold_id:hold.id,booker_id:uid};
 Object.assign(row,extra);
 return db.query('insert into public.bookings select (jsonb_populate_record(null::public.bookings,$1::jsonb)).* returning id',[JSON.stringify(row)]);
 }
 await assert.rejects(()=>book(first),e=>e.message.includes('HOLD_EXPIRED_OR_INVALID'));
 await db.query("update public.booking_payment_holds set expires_at=clock_timestamp()-interval '1 second' where id=$1",[first.id]);
 const next=await reserve();assert.notEqual(next.id,first.id);
 await assert.rejects(()=>book(first,a),e=>e.message.includes('HOLD_EXPIRED_OR_INVALID'));
 await assert.rejects(()=>book(next,b,{total_amount:1}),e=>e.message.includes('PRICE_CHANGED'));
 assert.equal((await db.query('select consumed_ref from public.booking_payment_holds where id=$1',[next.id])).rows[0].consumed_ref,null);
 await book(next);
 await assert.rejects(()=>book(next),e=>e.message.includes('HOLD_EXPIRED_OR_INVALID'));
 await choose(a);await assert.rejects(()=>reserve(),e=>e.message.includes('SLOT_UNAVAILABLE'));
 // Open Play places include active holds, not just saved bookings.
 const op=await reserve([],20,'openplay',18,23);await choose(b);
 await assert.rejects(()=>reserve([],5,'openplay',18,23),e=>e.message.includes('OPENPLAY_FULL_OR_HELD'));
 await choose(a);await db.query('select public.release_payment_hold($1)',[op.id]);await choose(b);
 assert((await reserve([],24,'openplay',18,23)).id);
 await choose('');await assert.rejects(()=>reserve(),e=>e.message.includes('SIGN_IN_REQUIRED'));
 await db.exec('set role anon');await assert.rejects(()=>db.query('select * from public.payment_hold_availability($1)',[date]));
 await db.close();console.log('PASS: 3-minute deadline, competing owner, retry no extension, private rows, expiry/release, one booking per hold, booked conflicts, midnight rental close, unchanged 11PM Open Play and held capacity');
})().catch(e=>{console.error(e);process.exitCode=1;});
