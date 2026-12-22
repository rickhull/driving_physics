require 'driving_physics'

module DrivingPhysics
  #  RotatingBody: Disk, RotationState, FrictionModel
  #          Disk: mass, radius, extent
  # RotationState: theta, omega (pos, vel)
  # FrictionModel: static, kinetic, viscous
  # This is the main physics component for automotive entities
  class RotatingBody < Data.define(:disk, :rotation, :friction_model)
    def initialize(mass:, radius:, extent:,
                   friction_model: FrictionModel.new)
        super(disk: Disk.new(mass:, radius:, extent:),
              rotation: RotationState.new,
              friction_model:)
    end

    def inertia      = disk.inertia
    def mass         = disk.mass
    def radius       = disk.radius
    def extent       = disk.extent
    def friction(tq) = friction_model.friction(tq, rotation.omega)
    def omega        = rotation.omega
  end

  # 3 mutable values: torque, angular position, and velocity
  # torque is transient: accumulated per frame and reset to zero
  # theta and omega are persistent, accumulating over time
  class RotationState < Struct.new(:torque, :theta, :omega)
    def initialize
      super(0.0, 0.0, 0.0)
    end
  end

  #
  # Rotating Bodies
  #

  class Crankshaft < RotatingBody
    def initialize(mass: 20, radius: 0.05, extent: 0.2,
                   friction_model: FrictionModel.new)
      super
    end
  end

  class Flywheel < RotatingBody
    def initialize(mass: 12, radius: 0.15, extent: 0.03,
                   friction_model: FrictionModel.new)
      super
    end
  end
  
  class Driveshaft < RotatingBody
    def initialize(mass: 10, radius: 0.04, extent: 1.5,
                   friction_model: FrictionModel.new)
      super
    end
  end
  
  # the pedals go from 0.0 to 1.0
  # clutch has an inverted meaning, where clutch_pedal 0.0 means clutch
  # value 1.0 (fully engaged).  When the pedal goes in, clutch_pedal is 1.0,
  # meaning clutch value 0.0 (totallly disengaged).
  class VehicleControls < Struct.new(:key_on,
                                     :key_cranking,
                                     :throttle_pedal,
                                     :brake_pedal,
                                     :clutch_pedal,
                                     :gear,
                                     :steer)
    def initialize(key_on: false,
                   key_cranking: false, 
                   throttle_pedal: 0.0,
                   brake_pedal: 0.0,
                   clutch_pedal: 0.0, 
                   gear: 0,                         # neutral
                   steer: 0.0)                      # center;(-1.0..1.0) (L..R)
      super(key_on, key_cranking,
            throttle_pedal, brake_pedal, clutch_pedal,
            gear, steer)
    end

    def key_on?
      self.key_on
    end

    def key_cranking?
      self.key_cranking
    end

    #def shift(new_gear)
      # depress clutch pedal (towards 1.0)
      # select new gear
      # blip throttle (rev match)
      # release clutch (towards 1.0)
    #end
  end

  #
  # CombustionEngine
  #

  class CombustionEngine
    # Systems will update the state; see CombustionEngine#state=
    STATE = [:off, :starting, :running]
    class InvalidState; end

    STALL_RPM = 500
    IDLE_RPM = 850
    STARTER_TORQUE = 25
    
    # more engine state
    # engine throttle may get updated by systems; make it accessible
    # attr_accessor :throttle

    # attr_reader, as systems update using guarded assignement, below
    attr_reader :state, :crankshaft, :flywheel, :torque_curve, :starter_torque

    def initialize(torque_curve: TorqueCurve.new,
                   starter_torque: STARTER_TORQUE,
                   crankshaft: Crankshaft.new,
                   flywheel: Flywheel.new)
      # @throttle = 0.0
      @torque_curve = torque_curve
      @starter_torque = starter_torque
      @crankshaft = crankshaft
      @flywheel = flywheel
      self.state = :off
    end

    def above_stall?
      self.rpm > STALL_RPM
    end

    def above_idle?
      self.rpm > IDLE_RPM
    end
    
    def state=(val)
      if STATE.include?(val)
        @state = val
      else
        raise(InvalidState, val.inspect)
      end
    end

    # combine crankshaft and flywheel inertia
    def inertia
      @crankshaft.inertia + @flywheel.inertia
    end

    # generated torque with no load
    def torque(throttle)
      @torque_curve.torque(self.rpm) * throttle
    end

    # based on crankshaft angular velocity
    def rpm
      Disk.rpm(@crankshaft.rotation.omega)
    end

    # combine crankshaft and flywheel friction; RotatingBody accounts for omega
    def rotating_friction(input_tq)
      @crankshaft.friction(input_tq) + @flywheel.friction(input_tq)
    end

    # generated torque net friction; sign is significant so: sum
#    def net_torque
#      tq = self.torque
#      tq + self.friction(tq)
#    end

    # angular acceleration net friction and load torque
#    def alpha(load_tq = 0.0)
#      (self.net_torque - load_tq) / self.inertia
#    end
  end


  #
  # Gearbox
  #

  class Gearbox
    class InvalidGear < RuntimeError; end
    
    # CONFIGURATION
    attr_reader :ratios, :input_shaft, :output_shaft, :final_drive
    
    # CONSTANTS
    REVERSE = -1
    REVERSE_RATIO = -1/10r
    NEUTRAL = 0
    NEUTRAL_RATIO = 0
    GEAR_MESH_EFF = 0.95
    
    # put FINAL_DRIVE but not REVERSE_RATIO into RATIOS
    # physical gear selection never return FINAL_DRIVE and will patch in
    # REVERSE AND NEUTRAL (at -1 and 0)
    FINAL_DRIVE = 11/41r  # 1st   2nd   3rd   4th 5th   6th
    RATIOS = [FINAL_DRIVE, 1/5r, 2/5r, 5/9r, 5/7r, 1r, 5/4r]

    def initialize(ratios: RATIOS)
      @ratios = ratios
      @input_shaft = RotatingBody.new(mass: 1.5, radius: 0.02, extent: 0.3)
      @output_shaft = RotatingBody.new(mass: 2.5, radius: 0.025, extent: 0.4)
      # the inertia and friction here will be used to model the selected gear
      @final_drive = RotatingBody.new(mass: 5.0, radius: 0.2, extent: 0.05)
    end

    def effective_inertia(gear)
      i = @input_shaft.inertia
      return i if gear == NEUTRAL

      gear_reduction = self.ratio(gear).abs  # input/output
      speed_ratio = 1.0 / gear_reduction     # output/input

      # add selected gear inertia, an approximation, tuneable
      i += 0.2 + 0.1 * gear_reduction

      # output shaft inertia reflects across selected gear
      i += @output_shaft.inertia * speed_ratio ** 2

      # final drive inertia reflects across gear and final drive
      final_ratio = self.final_ratio(gear).abs
      speed_ratio = 1.0 / final_ratio
      i += @final_drive.inertia * speed_ratio ** 2

      i
    end

    def effective_friction(input_torque, gear)
      @input_shaft.friction(input_torque) +
        @output_shaft.friction(input_torque * self.final_ratio(gear))
    end
    
    # Returns the internal ratio for a given gear number (1st = 1)
    def ratio(gear)
      case gear
      when REVERSE then REVERSE_RATIO
      when NEUTRAL then NEUTRAL_RATIO
      when (1..@ratios.size - 1) then @ratios[gear]
      else
        raise(InvalidGear, gear.inspect)
      end
    end

    def final_drive_ratio
      @ratios[0]
    end
    
    # Returns the total reduction for the selected gear (1st = 1)
    def final_ratio(gear)
      self.ratio(gear) * self.final_drive_ratio
    end
  end

  #
  # Utilities
  #
  
  # Component to transmit torque between components
  #class AppliedTorque < Struct.new(:value)
  #  def initialize(value: 0.0)
  #    super(value)
  #  end
  #end
end
