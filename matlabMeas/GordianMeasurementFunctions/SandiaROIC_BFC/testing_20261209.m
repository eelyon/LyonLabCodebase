check_stray = 0;
loading = 0;
shuttle_phiH1_1 = 0;
shuttle_round = 1;
cShuttle_sense1 = 0;

%% Testing for stray electrons in ccdH1
if check_stray == 1
    % MFLISweep1D_getSample('Guard1', 0.4, -3, -0.05, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',2);
    % rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,20)
    
    % shuttleSense2Sense1(pinout,ccdV,'numSteps',10,'vhigh',+2,'vlow',-3)
    % MFLISweep1D_getSample('Guard1', 0.4, -3, -0.05, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',2);
    % rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,20)
    
    loadSense1(pinout,ccdH1,-3,'numSteps',10,'vhigh',+2,'vlow',-3)
    MFLISweep1D_getSample('Guard1', 0.4, -3, -0.05, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',2);
    rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,20)
end

%% Loading electrons to Sense1
if loading == 1
    % MFLISweep1D_getSample('Guard1', 0.4, -3, -0.05, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',2);
    % rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,20)
    
    loadSense1(pinout,ccdH1,+1.91,'numSteps',10,'vhigh',+2,'vlow',-3)
    MFLISweep1D_getSample('Guard1', 0.4, -3, -0.1, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',2);
    rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,20)
end

if shuttle_phiH1_1 == 1
    %% Testing for shuttling to phi_h1_1 and e getting stuck
    MFLISweep1D_getSample('Guard1', 0.4, -3, -0.05, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',2);
    rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,20)
    
    shuttleSense1Sense2(pinout,ccdV,'numSteps',10,'vhigh',+1,'vlow',-3)
    MFLISweep1D_getSample('Guard1', 0.4, -3, -0.05, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',2);
    rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,20)
    
    rampDACVolts(pinout.d4.device,pinout.d4.port,vhigh,numSteps)
    rampDACVolts(pinout.d6.device,pinout.d6.port,vhigh,numSteps)
    rampDACVolts(pinout.d4.device,pinout.d4.port,vlow,numSteps)
    rampDACVolts(pinout.sense1_r.device,pinout.sense1_r.port,vhigh,numSteps)
    rampDACVolts(pinout.d6.device,pinout.d6.port,vlow,numSteps)
    rampDACVolts(pinout.guard1_r.device,pinout.guard1_r.port,vhigh,numSteps)
    rampDACVolts(pinout.twiddle1.device,pinout.twiddle1.port,vhigh,numSteps)
    rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,vhigh,numSteps)
    rampDACVolts(pinout.sense1_r.device,pinout.sense1_r.port,vlow,numSteps)
    rampDACVolts(pinout.sense1_l.device,pinout.sense1_l.port,vhigh,numSteps,20e-3)
    rampDACVolts(pinout.guard1_r.device,pinout.guard1_r.port,vlow,numSteps)
    resetSense1(pinout,numSteps)
    
    MFLISweep1D_getSample('Guard1', 0.4, -3, -0.1, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',2);
    rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,20)
    
    shuttleSense2Sense1(pinout,ccdV,'numSteps',10,'vhigh',+1,'vlow',-3)
    MFLISweep1D_getSample('Guard1', 0.4, -3, -0.1, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',2);
    rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,20)
end

%% Testing for shuttling to phi_h1_3 (next to phi_v_2) and back
if shuttle_round == 1
    MFLISweep1D_getSample('Guard1', 0.4, -2.4, -0.05, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',2);
    rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,10)
    
    for i = 1:5
        shuttleSense1Sense2(pinout,ccdV,'numSteps',10,'vhigh',+3,'vlow',-2)
        % MFLISweep1D_getSample('Guard1', 0.4, -3, -0.5, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',3);
        % rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,20)
        delay(1);
        shuttleSense2Sense1(pinout,ccdV,'numSteps',10,'vhigh',+3,'vlow',-2)
        MFLISweep1D_getSample('Guard1', 0.4, -2.4, -0.05, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',2);
        rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,10)
    end
end

%% Testing c-shuttling with Sense1
if cShuttle_sense1 == 1
    MFLISweep1D_getSample('Guard1', +0.4, -3, -0.05, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',2);
    rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,10)
    
    for i = 1:5
        shuttleSense1Sense2(pinout,ccdV,'numSteps',10,'vhigh',+2,'vlow',-3)
        delay(1)
        % shuttle_d4(pinout,+2,-3,10)
        % resetSense1(pinout,10)
    
        % MFLISweep1D_getSample('Guard1', 0.4, -3, -0.1, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',2);
        % rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,20)
    
        shuttleSense2Sense1(pinout,ccdV,'numSteps',10,'vhigh',+2,'vlow',-3)
        MFLISweep1D_getSample('Guard1', +0.4, -3, -0.05, 'dev32021', pinout.guard1_l.device, pinout.guard1_l.port, 0,'time_constant', 0.4,'filter_order',2);
        rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,10)
    end
end

function resetSense1(pinout,numSteps)
    % Reset sense1 for measurement
    rampDACVolts(pinout.guard1_r.device,pinout.guard1_r.port,-2,numSteps)
    rampDACVolts(pinout.d5.device,pinout.d5.port,-2,numSteps)
    rampDACVolts(pinout.sense1_l.device,pinout.sense1_l.port,0,numSteps,20e-3)
    rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,numSteps)
    rampDACVolts(pinout.twiddle1.device,pinout.twiddle1.port,0,numSteps)
end

function shuttle_d4(pinout,vhigh,vlow,numSteps)
    rampDACVolts(pinout.d4.device,pinout.d4.port,vhigh,numSteps)
    rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vlow,numSteps)
    rampDACVolts(pinout.phi_h1_1.device,pinout.phi_h1_1.port,vhigh,numSteps)
    rampDACVolts(pinout.d4.device,pinout.d4.port,vlow,numSteps)
    rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vhigh,numSteps)
    rampDACVolts(pinout.phi_h1_1.device,pinout.phi_h1_1.port,vlow,numSteps)
    rampDACVolts(pinout.d4.device,pinout.d4.port,vhigh,numSteps)
    rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vlow,numSteps)
    rampDACVolts(pinout.d6.device,pinout.d6.port,vhigh,numSteps)
    rampDACVolts(pinout.d4.device,pinout.d4.port,vlow,numSteps)
    rampDACVolts(pinout.sense1_r.device,pinout.sense1_r.port,vhigh,numSteps)
    rampDACVolts(pinout.d6.device,pinout.d6.port,vlow,numSteps)
    rampDACVolts(pinout.guard1_r.device,pinout.guard1_r.port,vhigh,numSteps)
    rampDACVolts(pinout.twiddle1.device,pinout.twiddle1.port,vhigh,numSteps)
    rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,vhigh,numSteps)
    rampDACVolts(pinout.sense1_r.device,pinout.sense1_r.port,vlow,numSteps)
    rampDACVolts(pinout.sense1_l.device,pinout.sense1_l.port,vhigh,numSteps,20e-3)
    rampDACVolts(pinout.guard1_r.device,pinout.guard1_r.port,vlow,numSteps)
end