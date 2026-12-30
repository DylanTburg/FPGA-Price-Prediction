"""Optional combinational equivalence check for the generated twelve-lane argmax."""
import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main():
    rtl = (ROOT/'generated/twelve.v').read_text()
    for c, width in enumerate((16, 16, 8)):
        if f'reg signed [{width-1}:0] s{c}_6_0;' not in rtl:
            raise ValueError('Final accumulator widths changed. Update the proof inputs.')
    start = rtl.index(' wire signed [17:0] d =')
    logic = rtl[start:rtl.index(' always @(posedge clk)', start)]
    assign = re.findall(r'decision <= (.*);', rtl)
    if len(assign) != 1:
        raise ValueError('Expected one registered decision assignment')
    design = """module check(input signed [15:0] s0_6_0,s1_6_0,
 input signed [7:0] s2_6_0,output ok);
""" + logic + f"""
 wire [1:0] actual = {assign[0]};
 wire signed [17:0] ref_d = s0_6_0;
 wire signed [17:0] ref_f = s1_6_0;
 wire signed [17:0] ref_r = s2_6_0;
 wire signed [17:0] ref_u = ref_r - ref_d - ref_f;
 wire [1:0] expected = (ref_d>=ref_f && ref_d>=ref_u) ? 0 : (ref_f>=ref_u ? 1 : 2);
 assign ok = (actual==expected && d==ref_d && f==ref_f && u==ref_u);
endmodule
"""
    with tempfile.TemporaryDirectory() as temp:
        (Path(temp)/'check.v').write_text(design)
        subprocess.run(['yosys', '-p', 'read_verilog check.v; prep -top check; '
                        'sat -verify -prove ok 1 -show-inputs'], cwd=temp, check=True)
    print('PASS final scores and argmax for all 40 accumulator bits')


if __name__ == '__main__':
    main()
