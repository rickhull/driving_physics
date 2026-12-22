require 'driving_physics/components'

module DrivingPhysics
  class ControlSystem
    def update(world, dt)
      # get VehicleControls for a CombustionEngine
      # do some sensible things in sequence

      world.query(VehicleControls, CombustionEngine).each { |id|
        controls = world.get!(id, VehicleControls)
        controls.key_on = true

        if world.time < 2
          # clutch in, disengaged for starting
          controls.clutch_pedal = 1.0
          controls.key_cranking = true
        else
          # slowly let the clutch out
          controls.key_cranking = false
          if controls.clutch_pedal > 0
            controls.clutch_pedal -= 0.1 * dt
          end
          controls.clutch_pedal = 0 if controls.clutch_pedal < 0
        end
      }
    end
  end
  
  class EngineTorqueSystem
    IDLE_THROTTLE = 0.05
    
    def stalled
      puts "ENGINE STALLED"
      :off
    end

    def user_off
      puts "USER TURNED ENGINE OFF"
      :off
    end

    def user_start
      puts "USER CRANKED THE ENGINE"
      :starting
    end

    def running
      puts "ENGINE IS RUNNING"
      :running
    end
    
    
    def update(world, dt)
      world.query(CombustionEngine, VehicleControls).each { |id|
        engine = world.get!(id, CombustionEngine)
        controls = world.get!(id, VehicleControls)
        cranking = controls.key_on? and controls.key_cranking?
        
        # state machine
        engine.state =
          case engine.state
          when :off
            cranking ? self.user_start : :off
          when :starting
            if cranking
              engine.above_idle? ? self.running : :starting
            else
              self.user_off
            end
          when :running
            if controls.key_on? and engine.above_stall?
              :running
            else
              self.stalled
            end
          end
        
        # cacluate generated torque for this frame
        tq = case engine.state
             when :off
               0.0
             when :starting
               engine.starter_torque
             when :running
               # attempt to idle even at zero throttle pedal
               val = controls.throttle_pedal
               val = IDLE_THROTTLE if val.zero? and !engine.above_idle?
               engine.torque(val)
             else
               raise("unexpected: #{engine.state.inspect}")
             end

        # accumulate generated torque on the crankshaft
        engine.crankshaft.rotation.torque += tq
      }
    end
  end

  class EngineBrakingSystem
    MAX_BRAKE_TORQUE = -1.0

    def update(world, dt)
      engine = world.get!(id, CombustionEngine)
      controls = world.get!(id, VehicleControls)

      # apply engine braking only if throttle is zero and we are in gear
      # braking force is amplified by gear ratio
      if controls.throttle_pedal.zero? and
        controls.clutch_pedal != 1.0 and
        controls.gear > 0
        #ratio = magic_gear_ratio_function()
        #engine.crankshaft.rotation.torque += MAX_BRAKE_TORQUE * ratio
      end
    end
  end

  class WheelBrakingSystem
    MAX_BRAKE_TORQUE = -10.0
    
    # once we have a facsimile of a drivetrain, we can think about applying
    # wheel braking according to the brake pedal
  end
  
  class DrivetrainSystem
    MAX_CLUTCH_TORQUE = 400.0 # Nm
    CLUTCH_DAMPING_FACTOR = 50.0

    def update(world, dt)
      world.query(CombustionEngine, Gearbox, VehicleControls).each { |id|
        engine = world.get!(id, CombustionEngine)
        gearbox = world.get!(id, Gearbox)
        controls = world.get!(id, VehicleControls)

        # clutch sits between the engine crankshaft and gearbox input shaft
        engine_omega = engine.crankshaft.rotation.omega
        gearbox_omega = gearbox.input_shaft.rotation.omega
        clutch_engagement = 1.0 - controls.clutch_pedal

        # determine max torque for this frame
        max_torque = MAX_CLUTCH_TORQUE * clutch_engagement

        # determine the ideal, equal, and opposite torques applied to each side
        slip = engine_omega - gearbox_omega
        ideal_torque = slip * CLUTCH_DAMPING_FACTOR

        # clamp the ideal torque to realistic physical maximum
        clutch_torque = ideal_torque.clamp(-max_torque, max_torque)

        # apply the torques
        engine.crankshaft.rotation.torque -= clutch_torque
        gearbox.input_shaft.rotation.torque += clutch_torque
      }
    end
  end
  
  class PhysicsIntegrationSystem
    def update(world, dt)
      world.query(CombustionEngine).each do |id|
        engine = world.get!(id, CombustionEngine)
        gearbox = world.get!(id, Gearbox)
        controls = world.get!(id, VehicleControls)

        #
        # Engine Assembly, crankshaft + flywheel
        #
        
        # get the crankshaft component and its torque
        crank = engine.crankshaft
        engine_torque = crank.rotation.torque

        # apply friction; determine acceleration
        engine_torque += engine.rotating_friction(engine_torque)
        alpha = engine_torque / engine.inertia

        # update kinematics; sync flywheel with crank
        crank.rotation.omega += alpha * dt
        crank.rotation.theta += crank.rotation.omega * dt
        engine.flywheel.rotation.omega = crank.rotation.omega
        engine.flywheel.rotation.theta = crank.rotation.theta
        
        # we've consumed the torque; reset the accumulator every frame
        crank.rotation.torque = 0

        #
        # Drivetrain Assembly, as seen from the input shaft
        #

        # get the gearbox and its input torque
        input_shaft = gearbox.input_shaft
        input_torque = input_shaft.rotation.torque

        # apply friction; determine acceleration
        input_torque +=
          gearbox.effective_friction(input_torque, controls.gear)
        alpha = input_torque / gearbox.effective_inertia(controls.gear)
        
        # update kinematics
        input_shaft.rotation.omega += alpha * dt
        input_shaft.rotation.theta += input_shaft.rotation.omega * dt

        # reset the torque accumulator
        input_shaft.rotation.torque = 0.0

        #
        # Gearbox Output
        #

        # get output shaft
        output_shaft = gearbox.output_shaft
        ratio = gearbox.ratio(controls.gear)
        final_drive = gearbox.final_drive
        final_ratio = gearbox.final_ratio(controls.gear)

        # adjust outut shaft speed if we're in gear
        unless ratio.zero?
          output_shaft.rotation.omega = input_shaft.rotation.omega / ratio
        end
        output_shaft.rotation.theta += output_shaft.rotation.omega * dt

        # adjust final drive speed if we're in gear
        unless final_ratio.zero?
          final_drive.rotation.omega = input_shaft.rotation.omega / final_ratio
        end
        final_drive.rotation.theta += final_drive.rotation.omega * dt
      end
    end
  end
end
