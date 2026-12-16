#!/usr/bin/env bash
set -eu
n=wltest$$
docker network create --internal "$n"
trap 'docker rm -f "$n-mail" "$n-sink" >/dev/null; docker network rm "$n"' EXIT
docker run -d --name "$n-sink" --network "$n" --network-alias sink node:22-bookworm node -e '
require("net").createServer(s=>{s.write("220 sink ESMTP\r\n");let data=false,buf="";
s.on("data",b=>{buf+=b;while(buf.includes("\r\n")){let i=buf.indexOf("\r\n"),l=buf.slice(0,i);buf=buf.slice(i+2);
if(data&&l!=="."){if(l.startsWith("DKIM-Signature:")||l==="test-body")console.log(l.slice(0,14));continue}
data=l==="DATA";s.write(data?"354 go\r\n":l==="QUIT"?"221 bye\r\n":"250 OK\r\n")}})}).listen(25)'
subnet=$(docker network inspect "$n" -f '{{(index .IPAM.Config 0).Subnet}}')
docker run -d --name "$n-mail" --network "$n" --network-alias mail -e MAIL_ALLOWED_NETWORK="$subnet" -e MAIL_HOSTNAME=mail.example.test -e MAIL_DOMAIN=example.test "$1"
sleep 4
docker logs "$n-mail" 2>&1|tail
docker exec "$n-mail" sh -c 'postconf -e "relayhost = [sink]:25"; postfix reload'
sleep 2
docker exec "$n-sink" node -e '
let s=require("net").connect(25,"mail"),cmd=["HELO backend","MAIL FROM:<no-reply@example.test>","RCPT TO:<user@remote.test>","DATA","From: no-reply@example.test\r\nTo: user@remote.test\r\nSubject: Verification\r\n\r\ntest-body\r\n.","QUIT"];
s.on("data",b=>{console.log(String(b));if(+String(b).slice(0,3)>=400)process.exit(1);if(cmd.length)s.write(cmd.shift()+"\r\n");else s.end()})'
sleep 3
docker logs "$n-mail" 2>&1|tail
docker logs "$n-sink" |grep test-body
