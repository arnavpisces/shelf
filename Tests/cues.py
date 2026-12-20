import wave,math,struct
slots=[(2,3.5),(4.5,6.7),(9,9.9),(10.4,11.9),(13.5,16.2),(18.1,19.2),(21.5,23.5),(24,25),(28,30.75),(31.2,32.4),(34,36),(38,38.9),(40,42.1),(44,46)]
def stamp(x):return f'00:00:{x:06.3f}'.replace('.',',')
for shift in [1.2,0,-0.8]:
 with open(str(shift)+'.srt','w') as f:
  for i,(a,b) in enumerate(slots):f.write(f'{i+1}\n{stamp(a+shift)} --> {stamp(b+shift)}\nA subtitle timing check {i+1}\n\n')
with wave.open('pattern.wav','wb') as w:
 w.setparams((1,2,16000,0,'NONE',''))
 samples=bytearray(16000*2*48)
 for a,b in slots:
  for i in range(int(a*16000),int(b*16000)):
   struct.pack_into('<h',samples,2*i,int(8000*math.sin(2*math.pi*i*521/16000)))
 w.writeframes(samples)
