"""Build a split register beside each tree and pipeline the imbalance products."""
import hashlib, json, re, sys
from pathlib import Path
sys.path.insert(0,'tools')
import compact

def generate():
    out=Path('build/path')
    raw=Path('generated/integer.json').read_bytes()
    sha=hashlib.sha256(raw).hexdigest()
    if sha!='e08008548d2badc67b3bb9263b223033fa374cac3d71330453f7a81f0d2d63c3':
        raise ValueError('Unexpected model')
    model=json.loads(raw)
    cuts=list(dict.fromkeys(tuple(p) for tree in model['splits'] for p in tree))
    if len(cuts)!=223: raise ValueError('Split count')
    source=compact.render(model,sha,False,True)
    compact.audit(model,source)
    dest=[]
    leaves=0
    for line in source.splitlines():
        if 'DONT_TOUCH' in line or 'always @(posedge clk) x' in line: continue
        if 'MAX_FANOUT' in line or re.match(r' assign c\d+ = x',line): continue
        if ' LUT6 #' in line:
            tree=int(re.search(r' t\d+_(\d+)_',line)[1])
            line=re.sub(r'\.I([0-5])\(c\d+\)',lambda m:f'.I{m[1]}(local_{tree}[{m[1]}])',line)
            if line.count(f'(local_{tree}[')!=6: raise ValueError('Malformed leaf wiring')
            leaves+=1
        dest.append(line.replace('module predictor(', 'module path_predictor(').replace(
            'input wire [255:0] features','input wire [222:0] predicates'))
        if 'assign out_valid=' in line:
            for t,tree in enumerate(model['splits']):
                ix=','.join(f'predicates[{cuts.index(tuple(p))}]' for p in reversed(tree))
                dest.append(f' (* DONT_TOUCH="TRUE" *) reg [5:0] local_{t};')
                dest.append(f' always @(posedge clk) local_{t} <= {{{ix}}};')
    if leaves!=1414:raise ValueError('Wrong number of leaf LUTs')
    (out/'forest.v').write_text('\n'.join(dest)+'\n')
    src=['// E0 quantities. E1 partials. E2 complete product. E3 predicate capture.']
    for lag in [0,4,16]:
        src.append(f""" reg [29:0] bid1_{lag},bid2_{lag};
 always @(posedge clk) begin bid1_{lag}<=uq[{lag}]; bid2_{lag}<=bid1_{lag}; end""")
    for j,(i,b) in enumerate(cuts):
        if not -32768<=b<32767: raise ValueError('Saturation boundary')
        if i in (3,11,12):
            lag={3:0,11:4,12:16}[i]
            # floor(4096*(U-V)/(U+V)) > b iff 8192*U >= (4097+b)*(U+V).
            # The sum fits 31 bits. Split into two unsigned DSP-sized inputs.
            c=4097+b
            if not 0<c<8192: raise ValueError('Coefficient range')
            src.append(f""" (* use_dsp="yes" *) reg [28:0] lo{j};
 (* use_dsp="yes" *) reg [27:0] hi{j};
 (* use_dsp="no" *) reg [43:0] rhs{j};
 always @(posedge clk) begin
    lo{j} <= total[{lag}][15:0] * 13'd{c};
    hi{j} <= total[{lag}][30:16] * 13'd{c};
    rhs{j} <= {{hi{j},16'd0}} + {{15'd0,lo{j}}};
 end
 assign keys[{j}] = {{1'b0,bid2_{lag},13'd0}} >= rhs{j};""")
        else:
            limit=(b+1)*(100 if i in (1,2,4,5,13,14) else 1)
            var={13:'flow4',14:'flow16'}.get(i,f'z2[{i}]')
            src.append(f" assign keys[{j}] = $signed({var}) >= 37'sh{limit & ((1<<37)-1):010x};")
    (out/'cuts.vh').write_text('\n'.join(src)+'\n')

if __name__=='__main__': generate()
