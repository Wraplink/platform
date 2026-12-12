
DO $$
DECLARE
 u uuid;
 mode text;
BEGIN
 FOREACH mode IN ARRAY ARRAY['developer','gaming'] LOOP
 u:=gen_random_uuid();
 INSERT INTO users(id,email,full_name,account_status,email_verified) VALUES(u,u::text||'@example.invalid','fixture','active',true);
 INSERT INTO plans(id,code,name,price_minor,currency,duration_days,data_limit_bytes) VALUES(u,u::text,'fixture',0,'USD',1,1048576);
 INSERT INTO user_subscriptions(id,user_id,plan_id,plan_code,plan_name,price_minor,currency,duration_days,data_limit_bytes,status,starts_at,expires_at) VALUES(u,u,u,u::text,'fixture',0,'USD',1,1048576,'active',now(),now()+interval '1 day');
 INSERT INTO network_entitlements(id,user_id,subscription_id,client_ip,status,activated_at,last_activity_at) VALUES(u,u,u,CASE WHEN mode='gaming' THEN '127.0.0.2'::inet ELSE '127.0.0.1'::inet END,'active',now(),now());
 INSERT INTO user_connection_modes(user_id,mode) VALUES(u,mode);
 END LOOP;
END $$;
INSERT INTO content_snapshots(source,sha256,domain_count,artifact)
 SELECT 'fixture',encode(sha256(data),'hex'),1,data FROM (SELECT convert_to(E'blocked.test\n','UTF8') data) f;
UPDATE content_protection SET active_id=1,checked_at=now();
