alpha = 0.503;
% cin = 4e-12;
% g = 28.1*0.89;
nsd1 = 1.75e-9*g1; % noise spectral density at optimal operation
nsd2 = 1.57e-9*g2; % noise spectral density at optimal operation

hemt1_v1e = Vrms_1e(alpha,cin1,g1)
hemt2_v1e = Vrms_1e(alpha,cin2,g2)

hemt1_snr1e = hemt1_v1e/nsd1 % for 1Hz BW
hemt2_snr1e = hemt2_v1e/nsd2 % for 1Hz BW

function Vrms = Vrms_1e(alpha,cin,g)
    qe = 1.602e-19;
    Vrms = (qe*alpha*g)/(cin*2*sqrt(2));
end