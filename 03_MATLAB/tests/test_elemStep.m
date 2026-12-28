function tests = test_elemStep
tests = functiontests(localfunctions);
end

function setupOnce(tc)
root = fileparts(fileparts(mfilename('fullpath')));
tc.applyFixture(matlab.unittest.fixtures.PathFixture(root));
tc.TestData.T = nbldpc.gf.tables();
end

function testMatchesBruteForce(tc)
rng(1);
A = rand(64,1);
B = rand(64,1);
expected = inf(64,1);
for a = 0:63
    for b = 0:63
        s = bitxor(a,b);
        expected(s+1) = min(expected(s+1), A(a+1) + B(b+1));
    end
end
out = nbldpc.decoder.elemStep(A, B, tc.TestData.T.xorIdx);
verifyEqual(tc, out, expected, 'AbsTol', 1e-12);
end

function testCertainSymbols(tc)
A = inf(64,1);  A(5+1) = 0;
B = inf(64,1);  B(9+1) = 0;
out = nbldpc.decoder.elemStep(A, B, tc.TestData.T.xorIdx);
verifyEqual(tc, find(out == 0) - 1, bitxor(5,9));
end
