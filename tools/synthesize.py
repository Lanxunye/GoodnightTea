"""Regenerate public prop sounds with Python 3 and ffmpeg, from the repo root."""
import array, math, random, re, subprocess, sys, wave
from pathlib import Path

rate = 44100
for folder in (Path('Sources/FeatureProps/Resources/PropSounds'), Path('Android/app/src/main/res/raw')):
    for file in sorted(folder.iterdir()):
        # Never overwrite the CC0 fireplace recording or its mix excerpt.
        if file.name in {"CandleCrackleLong.mp3", "candle.mp3", "fire_long.wav"}:
            continue
        name = file.stem.lower()
        if not re.match('hand|bell|gel|slime|fire|candle', name):
            continue
        rng = random.Random(name)
        bell = 'bell' in name
        fire = name.startswith(('fire', 'candle'))
        length = (10 if 'long' in name else 5) if fire else (1.4 if bell else .65)
        n = int(rate * length)
        samples = [0.] * n
        if bell:
            freq = rng.uniform(800, 1300)
            for j in range(n):
                t = j / rate
                samples[j] = sum(a * math.sin(2*math.pi*t*freq*r) * math.exp(-t*k)
                                 for a,r,k in [(0.13,1,4),(.07,1.012,5),(.05,2.63,8),(.02,4.2,10)])
        else:
            if fire:
                for j in range(n):
                    samples[j] = rng.uniform(-.009,.009)
            for _ in range(110 if fire else 24):
                start = rng.randrange(n)
                freq = rng.uniform(500,3200) if fire else rng.uniform(120,540)
                dur = rng.uniform(.005,.035) if fire else rng.uniform(.04,.14)
                for j in range(min(n-start,int(rate*dur))):
                    t = j / rate
                    x = t / dur
                    tone = rng.uniform(-1,1) if fire else math.sin(2*math.pi*freq*t*(1+x*.6))
                    samples[start+j] += .12*tone*math.sin(math.pi*x)*math.exp(-2*x)
        data = array.array('h')
        for j,s in enumerate(samples):
            v = int(32767 * min(1,j/100,(n-j)/600) * max(-.8,min(.8,s)))
            data.extend((v,v))
        if sys.byteorder != 'little':
            data.byteswap()
        if file.suffix == '.wav':
            with wave.open(str(file),'wb') as w:
                w.setparams((2,2,rate,n,'NONE',''))
                w.writeframes(data.tobytes())
        else:
            subprocess.run(['ffmpeg','-loglevel','error','-y','-f','s16le','-ar',str(rate),
                            '-ac','2','-i','pipe:0','-b:a','128k',str(file)],input=data.tobytes(),check=True)
