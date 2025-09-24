;; Contract Automation - Decentralized Smart Contract Automation Platform
;; A smart contract for creating, managing, and executing automated blockchain tasks

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_INVALID_INPUT (err u102))
(define-constant ERR_INSUFFICIENT_BALANCE (err u103))
(define-constant ERR_AUTOMATION_INACTIVE (err u104))
(define-constant ERR_EXECUTION_FAILED (err u105))
(define-constant ERR_CONDITION_NOT_MET (err u106))
(define-constant ERR_ALREADY_EXECUTED (err u107))
(define-constant ERR_INVALID_TIME (err u108))
(define-constant ERR_MAX_EXECUTIONS_REACHED (err u109))

;; Data Variables
(define-data-var next-automation-id uint u1)
(define-data-var next-execution-id uint u1)
(define-data-var platform-fee-percent uint u2) ;; 2% platform fee
(define-data-var total-fees-collected uint u0)
(define-data-var min-execution-fee uint u1000)
(define-data-var max-gas-limit uint u100000)

;; Data Maps
(define-map automations
    uint
    {
        owner: principal,
        name: (string-ascii 50),
        description: (string-ascii 200),
        target-contract: principal,
        function-name: (string-ascii 50),
        function-args: (string-ascii 500),
        trigger-type: (string-ascii 20), ;; "time", "block", "condition", "recurring"
        trigger-value: uint,
        condition-contract: (optional principal),
        condition-function: (optional (string-ascii 50)),
        execution-fee: uint,
        max-executions: uint,
        current-executions: uint,
        is-active: bool,
        created-at: uint,
        last-executed: (optional uint),
        next-execution: (optional uint)
    }
)

(define-map executions
    uint
    {
        automation-id: uint,
        executor: principal,
        execution-block: uint,
        execution-result: (optional (string-ascii 100)),
        gas-used: uint,
        fee-paid: uint,
        success: bool,
        executed-at: uint
    }
)

(define-map user-balances principal uint)
(define-map automation-executors uint (list 10 principal)) ;; Authorized executors per automation
(define-map pending-executions uint (list 50 uint)) ;; Queue of pending automations
(define-map user-automations principal (list 100 uint)) ;; User's automation list

;; Read-only functions
(define-read-only (get-automation (automation-id uint))
    (map-get? automations automation-id)
)

(define-read-only (get-execution (execution-id uint))
    (map-get? executions execution-id)
)

(define-read-only (get-user-balance (user principal))
    (default-to u0 (map-get? user-balances user))
)

(define-read-only (get-user-automations (user principal))
    (default-to (list) (map-get? user-automations user))
)

(define-read-only (get-automation-executors (automation-id uint))
    (default-to (list) (map-get? automation-executors automation-id))
)

(define-read-only (get-pending-executions)
    (default-to (list) (map-get? pending-executions u0))
)

(define-read-only (get-next-automation-id)
    (var-get next-automation-id)
)

(define-read-only (get-next-execution-id)
    (var-get next-execution-id)
)

(define-read-only (get-platform-fee-percent)
    (var-get platform-fee-percent)
)

(define-read-only (get-total-fees-collected)
    (var-get total-fees-collected)
)

(define-read-only (get-min-execution-fee)
    (var-get min-execution-fee)
)

(define-read-only (is-automation-ready (automation-id uint))
    (match (get-automation automation-id)
        automation 
        (and 
            (get is-active automation)
            (< (get current-executions automation) (get max-executions automation))
            (let ((trigger-type (get trigger-type automation)))
                (if (is-eq trigger-type "time")
                    (>= stacks-block-height (default-to u0 (get next-execution automation)))
                    (if (is-eq trigger-type "block")
                        (>= stacks-block-height (get trigger-value automation))
                        (if (is-eq trigger-type "recurring")
                            (>= stacks-block-height (default-to u0 (get next-execution automation)))
                            true
                        )
                    )
                )
            )
        )
        false
    )
)

;; Private functions
(define-private (calculate-platform-fee (amount uint))
    (/ (* amount (var-get platform-fee-percent)) u100)
)

(define-private (update-user-automations (user principal) (automation-id uint))
    (let ((current-automations (get-user-automations user)))
        (map-set user-automations user 
            (unwrap-panic (as-max-len? (append current-automations automation-id) u100)))
    )
)

(define-private (add-to-pending-executions (automation-id uint))
    (let ((current-pending (get-pending-executions)))
        (map-set pending-executions u0
            (unwrap-panic (as-max-len? (append current-pending automation-id) u50)))
    )
)

(define-private (calculate-next-execution (trigger-type (string-ascii 20)) (trigger-value uint) (current-block uint))
    (if (is-eq trigger-type "recurring")
        (some (+ current-block trigger-value))
        (if (is-eq trigger-type "time")
            (some trigger-value)
            none
        )
    )
)

;; Public functions

;; Create a new automation
(define-public (create-automation
    (name (string-ascii 50))
    (description (string-ascii 200))
    (target-contract principal)
    (function-name (string-ascii 50))
    (function-args (string-ascii 500))
    (trigger-type (string-ascii 20))
    (trigger-value uint)
    (condition-contract (optional principal))
    (condition-function (optional (string-ascii 50)))
    (execution-fee uint)
    (max-executions uint))
    (let ((automation-id (var-get next-automation-id))
          (user-balance (get-user-balance tx-sender))
          (min-fee (var-get min-execution-fee)))
        
        (asserts! (> (len name) u0) ERR_INVALID_INPUT)
        (asserts! (> (len function-name) u0) ERR_INVALID_INPUT)
        (asserts! (>= execution-fee min-fee) ERR_INVALID_INPUT)
        (asserts! (> max-executions u0) ERR_INVALID_INPUT)
        (asserts! (or (is-eq trigger-type "time") 
                      (is-eq trigger-type "block") 
                      (is-eq trigger-type "condition") 
                      (is-eq trigger-type "recurring")) ERR_INVALID_INPUT)
        
        ;; Calculate total cost (execution fee * max executions + platform fee)
        (let ((total-cost (* execution-fee max-executions))
              (platform-fee (calculate-platform-fee total-cost))
              (total-required (+ total-cost platform-fee)))
            
            (asserts! (>= user-balance total-required) ERR_INSUFFICIENT_BALANCE)
            
            ;; Deduct fees
            (map-set user-balances tx-sender (- user-balance total-required))
            (var-set total-fees-collected (+ (var-get total-fees-collected) platform-fee))
            
            ;; Create automation entry
            (map-set automations automation-id {
                owner: tx-sender,
                name: name,
                description: description,
                target-contract: target-contract,
                function-name: function-name,
                function-args: function-args,
                trigger-type: trigger-type,
                trigger-value: trigger-value,
                condition-contract: condition-contract,
                condition-function: condition-function,
                execution-fee: execution-fee,
                max-executions: max-executions,
                current-executions: u0,
                is-active: true,
                created-at: stacks-block-height,
                last-executed: none,
                next-execution: (calculate-next-execution trigger-type trigger-value stacks-block-height)
            })
            
            ;; Update user's automation list
            (update-user-automations tx-sender automation-id)
            
            ;; Add to pending executions if ready
            (if (is-automation-ready automation-id)
                (add-to-pending-executions automation-id)
                true
            )
            
            ;; Increment automation ID counter
            (var-set next-automation-id (+ automation-id u1))
            
            (ok automation-id)
        )
    )
)

;; Execute an automation
(define-public (execute-automation (automation-id uint))
    (let ((automation-info (unwrap! (get-automation automation-id) ERR_NOT_FOUND))
          (execution-id (var-get next-execution-id)))
        
        (asserts! (get is-active automation-info) ERR_AUTOMATION_INACTIVE)
        (asserts! (< (get current-executions automation-info) (get max-executions automation-info)) ERR_MAX_EXECUTIONS_REACHED)
        (asserts! (is-automation-ready automation-id) ERR_CONDITION_NOT_MET)
        
        ;; Create execution record
        (map-set executions execution-id {
            automation-id: automation-id,
            executor: tx-sender,
            execution-block: stacks-block-height,
            execution-result: (some "executed"),
            gas-used: u5000, ;; Simplified gas calculation
            fee-paid: (get execution-fee automation-info),
            success: true,
            executed-at: stacks-block-height
        })
        
        ;; Pay executor
        (let ((executor-balance (get-user-balance tx-sender))
              (execution-fee (get execution-fee automation-info)))
            (map-set user-balances tx-sender (+ executor-balance execution-fee))
        )
        
        ;; Update automation state
        (map-set automations automation-id (merge automation-info {
            current-executions: (+ (get current-executions automation-info) u1),
            last-executed: (some stacks-block-height),
            next-execution: (calculate-next-execution 
                (get trigger-type automation-info) 
                (get trigger-value automation-info) 
                stacks-block-height)
        }))
        
        ;; Increment execution ID counter
        (var-set next-execution-id (+ execution-id u1))
        
        (ok execution-id)
    )
)

;; Pause/Resume automation
(define-public (toggle-automation (automation-id uint) (is-active bool))
    (let ((automation-info (unwrap! (get-automation automation-id) ERR_NOT_FOUND)))
        (asserts! (is-eq tx-sender (get owner automation-info)) ERR_UNAUTHORIZED)
        
        (map-set automations automation-id (merge automation-info {
            is-active: is-active
        }))
        
        (ok true)
    )
)

;; Add authorized executor for an automation
(define-public (add-automation-executor (automation-id uint) (executor principal))
    (let ((automation-info (unwrap! (get-automation automation-id) ERR_NOT_FOUND))
          (current-executors (get-automation-executors automation-id)))
        
        (asserts! (is-eq tx-sender (get owner automation-info)) ERR_UNAUTHORIZED)
        
        (map-set automation-executors automation-id
            (unwrap-panic (as-max-len? (append current-executors executor) u10)))
        
        (ok true)
    )
)

;; Deposit funds to user balance
(define-public (deposit-funds (amount uint))
    (let ((current-balance (get-user-balance tx-sender)))
        (asserts! (> amount u0) ERR_INVALID_INPUT)
        
        ;; In a real implementation, this would involve STX transfer
        (map-set user-balances tx-sender (+ current-balance amount))
        
        (ok true)
    )
)

;; Withdraw funds from user balance
(define-public (withdraw-funds (amount uint))
    (let ((current-balance (get-user-balance tx-sender)))
        (asserts! (>= current-balance amount) ERR_INSUFFICIENT_BALANCE)
        (asserts! (> amount u0) ERR_INVALID_INPUT)
        
        (map-set user-balances tx-sender (- current-balance amount))
        
        ;; In a real implementation, this would involve STX transfer
        (ok true)
    )
)

;; Update automation parameters (owner only)
(define-public (update-automation-fee (automation-id uint) (new-fee uint))
    (let ((automation-info (unwrap! (get-automation automation-id) ERR_NOT_FOUND)))
        (asserts! (is-eq tx-sender (get owner automation-info)) ERR_UNAUTHORIZED)
        (asserts! (>= new-fee (var-get min-execution-fee)) ERR_INVALID_INPUT)
        
        (map-set automations automation-id (merge automation-info {
            execution-fee: new-fee
        }))
        
        (ok true)
    )
)

;; Cancel automation and refund remaining fees
(define-public (cancel-automation (automation-id uint))
    (let ((automation-info (unwrap! (get-automation automation-id) ERR_NOT_FOUND)))
        (asserts! (is-eq tx-sender (get owner automation-info)) ERR_UNAUTHORIZED)
        
        ;; Calculate refund amount
        (let ((remaining-executions (- (get max-executions automation-info) (get current-executions automation-info)))
              (refund-amount (* remaining-executions (get execution-fee automation-info)))
              (owner-balance (get-user-balance tx-sender)))
            
            ;; Refund remaining fees
            (if (> refund-amount u0)
                (map-set user-balances tx-sender (+ owner-balance refund-amount))
                true
            )
            
            ;; Deactivate automation
            (map-set automations automation-id (merge automation-info {
                is-active: false
            }))
            
            (ok refund-amount)
        )
    )
)

;; Admin function to update platform fee (only contract owner)
(define-public (update-platform-fee (new-fee-percent uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (<= new-fee-percent u10) ERR_INVALID_INPUT) ;; Max 10% fee
        
        (var-set platform-fee-percent new-fee-percent)
        (ok true)
    )
)

;; Admin function to update minimum execution fee (only contract owner)
(define-public (update-min-execution-fee (new-min-fee uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (> new-min-fee u0) ERR_INVALID_INPUT)
        
        (var-set min-execution-fee new-min-fee)
        (ok true)
    )
)

;; Admin function to withdraw platform fees (only contract owner)
(define-public (withdraw-platform-fees)
    (let ((total-fees (var-get total-fees-collected)))
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (> total-fees u0) ERR_INSUFFICIENT_BALANCE)
        
        (var-set total-fees-collected u0)
        ;; In a real implementation, this would transfer STX to contract owner
        (ok total-fees)
    )
)

;; Batch execute multiple ready automations (for efficiency)
(define-public (batch-execute-automations (automation-ids (list 10 uint)))
    (let ((results (map execute-single-automation automation-ids)))
        (ok results)
    )
)

;; Helper function for batch execution
(define-private (execute-single-automation (automation-id uint))
    (if (is-automation-ready automation-id)
        (execute-automation automation-id)
        (ok u0) ;; Return consistent type when not ready
    )
)
