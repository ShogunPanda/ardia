let n=0;const s=require("http").createServer((q,r)=>{r.setHeader("content-type","text/html");if(q.url==="/hits")return r.end(String(n));n++;
if(q.url==="/redirect"){r.writeHead(302,{location:"/landed"});return r.end()}
if(q.url==="/nostore")r.setHeader("cache-control","no-store");
if(q.url==="/form")return r.end("<form method=post action=/done><input name=x value=1></form>");
if(q.url==="/frames")return r.end("<iframe src=/inner1></iframe>");
q.resume();r.end("<title>"+q.url+"</title>"+q.url)});s.listen(0,"127.0.0.1",()=>console.log(s.address().port))
