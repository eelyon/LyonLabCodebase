
%% Current Workspace

% sweep gates
sweepGatesforTransport(controlDAC,STOBiasEPort,StmEPort,STIBiasEPort,DoorEInPort,DoorEOutPort,TwiddleEPort,SenseEPort,TopEPort,3.5,'Pos');
sweepGatesBackToZero(controlDAC,STOBiasCPort,StmCPort,STIBiasCPort,DoorCInPort,DoorCOutPort,TwiddleCPort,SenseCPort,TopCPort,3.5,'Pos');

% open and close doors
sigDACRampVoltage(controlDAC,DoorEOutPort,3.5,numSteps);
sigDACRampVoltage(controlDAC,DoorEOutPort,2.5,numSteps);


sigDACRampVoltage(controlDAC,DoorCOutPort,0,numSteps);
sigDACRampVoltage(controlDAC,DoorCOutPort,-1,numSteps);
sigDACRampVoltage(controlDAC,DoorCOutPort,-3,numSteps);
sigDACRampVoltage(controlDAC,DoorCOutPort,-7,numSteps);
sigDACRampVoltage(controlDAC,DoorCOutPort,-9,numSteps);


sigDACRampVoltage(controlDAC,[DoorCInPort,TwiddleCPort,SenseCPort,DoorCOutPort],[-1,-1,0,0],numSteps);
sigDACRampVoltage(controlDAC,[DoorCInPort,TwiddleCPort,SenseCPort,DoorCOutPort],[-1,-1,-1,0],numSteps);
sigDACRampVoltage(controlDAC,[DoorCInPort,TwiddleCPort,SenseCPort,DoorCOutPort],[-1,-1,-1,-1],numSteps);


% clean and load fresh electrons on C side
sigDACRampVoltage(controlDAC,DoorCOutPort,-1,numSteps);
sigDACRampVoltage(controlDAC,[STOBiasCPort,StmCPort,STIBiasCPort],[STCVoltage+0.5,STCVoltage+0.5,STCVoltage+0.5],numSteps);
sigDACRampVoltage(controlDAC,DoorCInPort,STCVoltage,numSteps);
delay(1)
sigDACRampVoltage(controlDAC,DoorCInPort,STCVoltage-1,numSteps);
sigDACRampVoltage(controlDAC,[STOBiasCPort,StmCPort,STIBiasCPort],[STCVoltage-0.4,STCVoltage-0.3,STCVoltage-0.3],numSteps);
sigDACRampVoltage(controlDAC,DoorCInPort,STCVoltage,numSteps);
delay(1)
sigDACRampVoltage(controlDAC,DoorCInPort,STCVoltage-1,numSteps);
sigDACRampVoltage(controlDAC,[STOBiasCPort,StmCPort,STIBiasCPort],[STCVoltage,STCVoltage,STCVoltage],numSteps);

% clean electrons out on E side
sigDACRampVoltage(controlDAC,DoorEInPort,STVoltage,numSteps); % open door
sigDACRampVoltage(controlDAC,DoorEInPort,STVoltage-1,numSteps); % close door

% suck electrons back
sigDACRampVoltage(controlDAC,[TwiddleCPort,SenseCPort,DoorCOutPort],[1,1,1],numSteps);
sigDACRampVoltage(controlDAC,[TwiddleCPort,SenseCPort,DoorCOutPort],[1,1,-1],numSteps);
sigDACRampVoltage(controlDAC,[TwiddleCPort,SenseCPort,DoorCOutPort],[0,0,-1],numSteps);

% tilt thin film more
sigDACRampVoltage(controlDAC,[TfEPort,TfCPort,BEPort,BCPort],[3,0.5,2.9,0.4],numSteps);
sigDACRampVoltage(controlDAC,BCPort,-2,numSteps);
sigDACRampVoltage(controlDAC,TfCPort,-2,numSteps);
sigDACRampVoltage(controlDAC,[TfEPort,TfCPort,BEPort,BCPort],[-2,-2,-2,-2],numSteps);

% suck more electrons other side
sigDACRampVoltage(controlDAC,[TwiddleEPort,SenseEPort,DoorEOutPort],[4,4,3.5],numSteps);
sigDACRampVoltage(controlDAC,DoorEOutPort,2.5,numSteps);
sigDACRampVoltage(controlDAC,[TwiddleEPort,SenseEPort,DoorEOutPort],[3.5,3.5,2.5],numSteps);


sigDACRampVoltage(controlDAC,[TfEPort,TfCPort,BEPort,BCPort],[3,0.5,3.5,1],numSteps);


%shoot your shot
sigDACRampVoltage(controlDAC,DoorCOutPort,-1,numSteps);
sigDACRampVoltage(controlDAC,DoorCInPort,STCVoltage,numSteps);
delay(1)
sigDACRampVoltage(controlDAC,DoorCInPort,STCVoltage-1,numSteps);

sigDACRampVoltage(controlDAC,DoorCOutPort,0,numSteps);
sigDACRampVoltage(controlDAC,DoorCOutPort,-1,numSteps);
sigDACRampVoltage(controlDAC,DoorCOutPort,-9,numSteps);