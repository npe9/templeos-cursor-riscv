# probe.py ELF LINESFILE QEMU...: types each line of LINESFILE at a prompt image, prints the transcript
import re,subprocess,sys,time,os,select
lines=[l.rstrip('\n') for l in open(sys.argv[2]) if l.strip()]
p=subprocess.Popen(sys.argv[3:]+['-kernel',sys.argv[1]],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
buf=b''
def wait(pat,n,t=60):
    global buf
    end=time.time()+t
    while len(re.findall(pat,buf.replace(b'\r',b''),re.M))<n and time.time()<end and p.poll() is None:
        if select.select([p.stdout],[],[],0.2)[0]: buf+=os.read(p.stdout.fileno(),65536)
wait(rb'^> ',1,120)
start=len(buf)
for l in lines:
    n=len(re.findall(rb'^> ',buf.replace(b'\r',b''),re.M))
    p.stdin.write(l.encode()+b'\r'); p.stdin.flush(); wait(rb'^> ',n+1,30)
p.kill()
print(buf[start:].decode('latin1').replace('\r',''))
