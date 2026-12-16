export type Json = string | number | boolean | null | { [key: string]: Json | undefined } | Json[]

export type Database = {

  "app": {
          Tables: {
            "business_settings": {
                  Row: {
                    "code": string,"edited_by": string | null,"updated_at": string,"value": NonNullable<Json>,"version": number
                  }
                  ComputedFields: never
                  Insert: {
                    "code": string,"edited_by"?: string | null,"updated_at"?: string,"value": NonNullable<Json>,"version"?: number
                  }
                  Update: {
                    "code"?: string,"edited_by"?: string | null,"updated_at"?: string,"value"?: NonNullable<Json>,"version"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "business_settings_edited_by_fkey"
      columns: ["edited_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    }
                  ]
                },"case_notes": {
                  Row: {
                    "author_id": string,"body": string,"case_id": string,"created_at": string,"id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "author_id": string,"body": string,"case_id": string,"created_at"?: string,"id"?: string
                  }
                  Update: {
                    "author_id"?: string,"body"?: string,"case_id"?: string,"created_at"?: string,"id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "case_notes_author_id_fkey"
      columns: ["author_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    },{
      foreignKeyName: "case_notes_case_id_fkey"
      columns: ["case_id"]
isOneToOne: false
      referencedRelation: "housing_cases"
      referencedColumns: ["id"]
    }
                  ]
                },"case_status_history": {
                  Row: {
                    "actor_id": string,"case_id": string,"created_at": string,"from_state": string | null,"id": string,"reason": string,"to_state": string,"version": number
                  }
                  ComputedFields: never
                  Insert: {
                    "actor_id": string,"case_id": string,"created_at"?: string,"from_state"?: string | null,"id"?: string,"reason": string,"to_state": string,"version": number
                  }
                  Update: {
                    "actor_id"?: string,"case_id"?: string,"created_at"?: string,"from_state"?: string | null,"id"?: string,"reason"?: string,"to_state"?: string,"version"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "case_status_history_actor_id_fkey"
      columns: ["actor_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    },{
      foreignKeyName: "case_status_history_case_id_fkey"
      columns: ["case_id"]
isOneToOne: false
      referencedRelation: "housing_cases"
      referencedColumns: ["id"]
    }
                  ]
                },"consent_records": {
                  Row: {
                    "actor_id": string | null,"customer_id": string,"id": string,"kind": string,"policy_version": string,"recorded_at": string,"screening_id": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "actor_id"?: string | null,"customer_id": string,"id"?: string,"kind": string,"policy_version": string,"recorded_at"?: string,"screening_id"?: string | null
                  }
                  Update: {
                    "actor_id"?: string | null,"customer_id"?: string,"id"?: string,"kind"?: string,"policy_version"?: string,"recorded_at"?: string,"screening_id"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "consent_records_actor_id_fkey"
      columns: ["actor_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    },{
      foreignKeyName: "consent_records_customer_id_fkey"
      columns: ["customer_id"]
isOneToOne: false
      referencedRelation: "customers"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "consent_records_screening_id_customer_id_fkey"
      columns: ["screening_id","customer_id"]
isOneToOne: false
      referencedRelation: "screening_requests"
      referencedColumns: ["id","customer_id"]
    }
                  ]
                },"customer_invitations": {
                  Row: {
                    "claimed_at": string | null,"created_at": string,"customer_id": string,"destination": string,"expected_user_id": string,"expires_at": string,"id": string,"revoked_at": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "claimed_at"?: string | null,"created_at"?: string,"customer_id": string,"destination": string,"expected_user_id": string,"expires_at"?: string,"id"?: string,"revoked_at"?: string | null
                  }
                  Update: {
                    "claimed_at"?: string | null,"created_at"?: string,"customer_id"?: string,"destination"?: string,"expected_user_id"?: string,"expires_at"?: string,"id"?: string,"revoked_at"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "customer_invitations_customer_id_fkey"
      columns: ["customer_id"]
isOneToOne: false
      referencedRelation: "customers"
      referencedColumns: ["id"]
    }
                  ]
                },"customer_notes": {
                  Row: {
                    "author_id": string,"body": string,"created_at": string,"customer_id": string,"id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "author_id": string,"body": string,"created_at"?: string,"customer_id": string,"id"?: string
                  }
                  Update: {
                    "author_id"?: string,"body"?: string,"created_at"?: string,"customer_id"?: string,"id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "customer_notes_author_id_fkey"
      columns: ["author_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    },{
      foreignKeyName: "customer_notes_customer_id_fkey"
      columns: ["customer_id"]
isOneToOne: false
      referencedRelation: "customers"
      referencedColumns: ["id"]
    }
                  ]
                },"customers": {
                  Row: {
                    "auth_user_id": string | null,"created_at": string,"email": string | null,"first_name": string,"id": string,"last_name": string,"phone": string | null,"preference": string,"status": string,"updated_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "auth_user_id"?: string | null,"created_at"?: string,"email"?: string | null,"first_name": string,"id"?: string,"last_name": string,"phone"?: string | null,"preference": string,"status"?: string,"updated_at"?: string
                  }
                  Update: {
                    "auth_user_id"?: string | null,"created_at"?: string,"email"?: string | null,"first_name"?: string,"id"?: string,"last_name"?: string,"phone"?: string | null,"preference"?: string,"status"?: string,"updated_at"?: string
                  }
                  Relationships: [

                  ]
                },"housing_cases": {
                  Row: {
                    "assigned_to": string,"created_at": string,"id": string,"next_step": string | null,"reference": string,"screening_id": string,"status": string,"updated_at": string,"version": number
                  }
                  ComputedFields: never
                  Insert: {
                    "assigned_to": string,"created_at"?: string,"id"?: string,"next_step"?: string | null,"reference"?: string,"screening_id": string,"status"?: string,"updated_at"?: string,"version"?: number
                  }
                  Update: {
                    "assigned_to"?: string,"created_at"?: string,"id"?: string,"next_step"?: string | null,"reference"?: string,"screening_id"?: string,"status"?: string,"updated_at"?: string,"version"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "housing_cases_assigned_to_fkey"
      columns: ["assigned_to"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    },{
      foreignKeyName: "housing_cases_screening_id_fkey"
      columns: ["screening_id"]
isOneToOne: true
      referencedRelation: "screening_requests"
      referencedColumns: ["id"]
    }
                  ]
                },"housing_matches": {
                  Row: {
                    "case_id": string,"created_at": string,"created_by": string,"id": string,"presented_at": string | null,"property_id": string,"rationale": string,"state": string,"verified_at": string | null,"version": number
                  }
                  ComputedFields: never
                  Insert: {
                    "case_id": string,"created_at"?: string,"created_by": string,"id"?: string,"presented_at"?: string | null,"property_id": string,"rationale": string,"state"?: string,"verified_at"?: string | null,"version"?: number
                  }
                  Update: {
                    "case_id"?: string,"created_at"?: string,"created_by"?: string,"id"?: string,"presented_at"?: string | null,"property_id"?: string,"rationale"?: string,"state"?: string,"verified_at"?: string | null,"version"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "housing_matches_case_id_fkey"
      columns: ["case_id"]
isOneToOne: false
      referencedRelation: "housing_cases"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "housing_matches_created_by_fkey"
      columns: ["created_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    },{
      foreignKeyName: "housing_matches_property_id_fkey"
      columns: ["property_id"]
isOneToOne: false
      referencedRelation: "properties"
      referencedColumns: ["id"]
    }
                  ]
                },"invoice_items": {
                  Row: {
                    "id": string,"invoice_id": string,"kind": string,"label": string,"line_cents": number | null,"quantity": number,"service_code": string,"unit_cents": number
                  }
                  ComputedFields: never
                  Insert: {
                    "id"?: string,"invoice_id": string,"kind": string,"label": string,"line_cents"?: never,"quantity": number,"service_code": string,"unit_cents": number
                  }
                  Update: {
                    "id"?: string,"invoice_id"?: string,"kind"?: string,"label"?: string,"line_cents"?: never,"quantity"?: number,"service_code"?: string,"unit_cents"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "invoice_items_invoice_id_fkey"
      columns: ["invoice_id"]
isOneToOne: false
      referencedRelation: "invoices"
      referencedColumns: ["id"]
    }
                  ]
                },"invoices": {
                  Row: {
                    "currency": string,"id": string,"invoice_number": string,"issued_at": string,"quote_id": string,"settled_at": string | null,"status": string,"total_cents": number,"verified_cents": number
                  }
                  ComputedFields: never
                  Insert: {
                    "currency"?: string,"id"?: string,"invoice_number"?: string,"issued_at"?: string,"quote_id": string,"settled_at"?: string | null,"status"?: string,"total_cents": number,"verified_cents"?: number
                  }
                  Update: {
                    "currency"?: string,"id"?: string,"invoice_number"?: string,"issued_at"?: string,"quote_id"?: string,"settled_at"?: string | null,"status"?: string,"total_cents"?: number,"verified_cents"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "invoices_quote_id_fkey"
      columns: ["quote_id"]
isOneToOne: true
      referencedRelation: "quotes"
      referencedColumns: ["id"]
    }
                  ]
                },"landlords": {
                  Row: {
                    "contact_name": string | null,"created_at": string,"display_name": string,"email": string | null,"id": string,"phone": string | null,"state": string,"updated_at": string,"verification_ref": string | null,"verified_at": string | null,"verified_by": string | null,"version": number
                  }
                  ComputedFields: never
                  Insert: {
                    "contact_name"?: string | null,"created_at"?: string,"display_name": string,"email"?: string | null,"id"?: string,"phone"?: string | null,"state"?: string,"updated_at"?: string,"verification_ref"?: string | null,"verified_at"?: string | null,"verified_by"?: string | null,"version"?: number
                  }
                  Update: {
                    "contact_name"?: string | null,"created_at"?: string,"display_name"?: string,"email"?: string | null,"id"?: string,"phone"?: string | null,"state"?: string,"updated_at"?: string,"verification_ref"?: string | null,"verified_at"?: string | null,"verified_by"?: string | null,"version"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "landlords_verified_by_fkey"
      columns: ["verified_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    }
                  ]
                },"notifications": {
                  Row: {
                    "created_at": string,"entity_id": string | null,"id": string,"kind": string,"read_at": string | null,"recipient_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"entity_id"?: string | null,"id"?: string,"kind": string,"read_at"?: string | null,"recipient_id": string
                  }
                  Update: {
                    "created_at"?: string,"entity_id"?: string | null,"id"?: string,"kind"?: string,"read_at"?: string | null,"recipient_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "notifications_recipient_id_fkey"
      columns: ["recipient_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    }
                  ]
                },"payments": {
                  Row: {
                    "amount_cents": number,"created_at": string,"currency": string,"evidence_ref": string,"id": string,"invoice_id": string,"method": string,"received_at": string,"recorder_id": string,"reversal_reason": string | null,"reversed_at": string | null,"reversed_by": string | null,"review_reason": string | null,"source": string,"status": string,"verified_at": string | null,"verifier_id": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "amount_cents": number,"created_at"?: string,"currency"?: string,"evidence_ref": string,"id"?: string,"invoice_id": string,"method": string,"received_at": string,"recorder_id": string,"reversal_reason"?: string | null,"reversed_at"?: string | null,"reversed_by"?: string | null,"review_reason"?: string | null,"source"?: string,"status"?: string,"verified_at"?: string | null,"verifier_id"?: string | null
                  }
                  Update: {
                    "amount_cents"?: number,"created_at"?: string,"currency"?: string,"evidence_ref"?: string,"id"?: string,"invoice_id"?: string,"method"?: string,"received_at"?: string,"recorder_id"?: string,"reversal_reason"?: string | null,"reversed_at"?: string | null,"reversed_by"?: string | null,"review_reason"?: string | null,"source"?: string,"status"?: string,"verified_at"?: string | null,"verifier_id"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "payments_invoice_id_fkey"
      columns: ["invoice_id"]
isOneToOne: false
      referencedRelation: "invoices"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "payments_recorder_id_fkey"
      columns: ["recorder_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    },{
      foreignKeyName: "payments_reversed_by_fkey"
      columns: ["reversed_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    },{
      foreignKeyName: "payments_verifier_id_fkey"
      columns: ["verifier_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    }
                  ]
                },"permissions": {
                  Row: {
                    "code": string,"description": string
                  }
                  ComputedFields: never
                  Insert: {
                    "code": string,"description": string
                  }
                  Update: {
                    "code"?: string,"description"?: string
                  }
                  Relationships: [

                  ]
                },"profiles": {
                  Row: {
                    "created_at": string,"display_name": string,"updated_at": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"display_name": string,"updated_at"?: string,"user_id": string
                  }
                  Update: {
                    "created_at"?: string,"display_name"?: string,"updated_at"?: string,"user_id"?: string
                  }
                  Relationships: [

                  ]
                },"properties": {
                  Row: {
                    "address_line": string,"available_on": string | null,"bedrooms": number,"city": string,"created_at": string,"deposit_cents": number | null,"housing_type": string,"id": string,"label": string,"landlord_id": string,"postal_code": string,"region": string,"rent_cents": number,"requirements_summary": string | null,"source_url": string | null,"state": string,"updated_at": string,"valid_until": string | null,"verification_ref": string | null,"verified_at": string | null,"verified_by": string | null,"version": number
                  }
                  ComputedFields: never
                  Insert: {
                    "address_line": string,"available_on"?: string | null,"bedrooms": number,"city": string,"created_at"?: string,"deposit_cents"?: number | null,"housing_type": string,"id"?: string,"label": string,"landlord_id": string,"postal_code": string,"region": string,"rent_cents": number,"requirements_summary"?: string | null,"source_url"?: string | null,"state"?: string,"updated_at"?: string,"valid_until"?: string | null,"verification_ref"?: string | null,"verified_at"?: string | null,"verified_by"?: string | null,"version"?: number
                  }
                  Update: {
                    "address_line"?: string,"available_on"?: string | null,"bedrooms"?: number,"city"?: string,"created_at"?: string,"deposit_cents"?: number | null,"housing_type"?: string,"id"?: string,"label"?: string,"landlord_id"?: string,"postal_code"?: string,"region"?: string,"rent_cents"?: number,"requirements_summary"?: string | null,"source_url"?: string | null,"state"?: string,"updated_at"?: string,"valid_until"?: string | null,"verification_ref"?: string | null,"verified_at"?: string | null,"verified_by"?: string | null,"version"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "properties_landlord_id_fkey"
      columns: ["landlord_id"]
isOneToOne: false
      referencedRelation: "landlords"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "properties_verified_by_fkey"
      columns: ["verified_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    }
                  ]
                },"quote_items": {
                  Row: {
                    "id": string,"kind": string,"label": string,"line_cents": number | null,"quantity": number,"quote_id": string,"service_code": string,"service_id": string,"unit_cents": number
                  }
                  ComputedFields: never
                  Insert: {
                    "id"?: string,"kind": string,"label": string,"line_cents"?: never,"quantity"?: number,"quote_id": string,"service_code": string,"service_id": string,"unit_cents": number
                  }
                  Update: {
                    "id"?: string,"kind"?: string,"label"?: string,"line_cents"?: never,"quantity"?: number,"quote_id"?: string,"service_code"?: string,"service_id"?: string,"unit_cents"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "quote_items_quote_id_fkey"
      columns: ["quote_id"]
isOneToOne: false
      referencedRelation: "quotes"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "quote_items_service_id_fkey"
      columns: ["service_id"]
isOneToOne: false
      referencedRelation: "service_catalog"
      referencedColumns: ["id"]
    }
                  ]
                },"quotes": {
                  Row: {
                    "accepted_at": string | null,"accepted_by": string | null,"case_id": string,"created_at": string,"created_by": string,"currency": string,"expires_at": string | null,"id": string,"manual_method": string | null,"match_id": string,"payment_instructions": string | null,"published_at": string | null,"status": string,"terms_text": string | null,"terms_version": string | null,"total_cents": number,"version": number
                  }
                  ComputedFields: never
                  Insert: {
                    "accepted_at"?: string | null,"accepted_by"?: string | null,"case_id": string,"created_at"?: string,"created_by": string,"currency"?: string,"expires_at"?: string | null,"id"?: string,"manual_method"?: string | null,"match_id": string,"payment_instructions"?: string | null,"published_at"?: string | null,"status"?: string,"terms_text"?: string | null,"terms_version"?: string | null,"total_cents"?: number,"version"?: number
                  }
                  Update: {
                    "accepted_at"?: string | null,"accepted_by"?: string | null,"case_id"?: string,"created_at"?: string,"created_by"?: string,"currency"?: string,"expires_at"?: string | null,"id"?: string,"manual_method"?: string | null,"match_id"?: string,"payment_instructions"?: string | null,"published_at"?: string | null,"status"?: string,"terms_text"?: string | null,"terms_version"?: string | null,"total_cents"?: number,"version"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "quotes_accepted_by_fkey"
      columns: ["accepted_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    },{
      foreignKeyName: "quotes_case_id_fkey"
      columns: ["case_id"]
isOneToOne: false
      referencedRelation: "housing_cases"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "quotes_created_by_fkey"
      columns: ["created_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    },{
      foreignKeyName: "quotes_match_id_case_id_fkey"
      columns: ["match_id","case_id"]
isOneToOne: false
      referencedRelation: "housing_matches"
      referencedColumns: ["id","case_id"]
    }
                  ]
                },"role_permissions": {
                  Row: {
                    "permission_code": string,"role_code": string
                  }
                  ComputedFields: never
                  Insert: {
                    "permission_code": string,"role_code": string
                  }
                  Update: {
                    "permission_code"?: string,"role_code"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "role_permissions_permission_code_fkey"
      columns: ["permission_code"]
isOneToOne: false
      referencedRelation: "permissions"
      referencedColumns: ["code"]
    },{
      foreignKeyName: "role_permissions_role_code_fkey"
      columns: ["role_code"]
isOneToOne: false
      referencedRelation: "roles"
      referencedColumns: ["code"]
    }
                  ]
                },"roles": {
                  Row: {
                    "code": string,"label": string
                  }
                  ComputedFields: never
                  Insert: {
                    "code": string,"label": string
                  }
                  Update: {
                    "code"?: string,"label"?: string
                  }
                  Relationships: [

                  ]
                },"screening_requests": {
                  Row: {
                    "assigned_to": string | null,"bedrooms": number,"budget_cents": number,"city_or_area": string,"customer_id": string,"desired_move_on": string | null,"funds_status": string,"housing_type": string | null,"id": string,"move_timeframe": string,"notes": string | null,"prior_evictions": boolean,"reference": string,"state": string | null,"status": string,"submitted_at": string,"verifiable_income": boolean,"version": number
                  }
                  ComputedFields: never
                  Insert: {
                    "assigned_to"?: string | null,"bedrooms": number,"budget_cents": number,"city_or_area": string,"customer_id": string,"desired_move_on"?: string | null,"funds_status": string,"housing_type"?: string | null,"id"?: string,"move_timeframe": string,"notes"?: string | null,"prior_evictions": boolean,"reference"?: string,"state"?: string | null,"status"?: string,"submitted_at"?: string,"verifiable_income": boolean,"version"?: number
                  }
                  Update: {
                    "assigned_to"?: string | null,"bedrooms"?: number,"budget_cents"?: number,"city_or_area"?: string,"customer_id"?: string,"desired_move_on"?: string | null,"funds_status"?: string,"housing_type"?: string | null,"id"?: string,"move_timeframe"?: string,"notes"?: string | null,"prior_evictions"?: boolean,"reference"?: string,"state"?: string | null,"status"?: string,"submitted_at"?: string,"verifiable_income"?: boolean,"version"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "screening_requests_assigned_to_fkey"
      columns: ["assigned_to"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    },{
      foreignKeyName: "screening_requests_customer_id_fkey"
      columns: ["customer_id"]
isOneToOne: false
      referencedRelation: "customers"
      referencedColumns: ["id"]
    }
                  ]
                },"screening_reviews": {
                  Row: {
                    "created_at": string,"follow_up_at": string | null,"id": string,"internal_note": string | null,"outcome": string,"reviewer_id": string,"screening_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"follow_up_at"?: string | null,"id"?: string,"internal_note"?: string | null,"outcome": string,"reviewer_id": string,"screening_id": string
                  }
                  Update: {
                    "created_at"?: string,"follow_up_at"?: string | null,"id"?: string,"internal_note"?: string | null,"outcome"?: string,"reviewer_id"?: string,"screening_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "screening_reviews_reviewer_id_fkey"
      columns: ["reviewer_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    },{
      foreignKeyName: "screening_reviews_screening_id_fkey"
      columns: ["screening_id"]
isOneToOne: false
      referencedRelation: "screening_requests"
      referencedColumns: ["id"]
    }
                  ]
                },"service_catalog": {
                  Row: {
                    "active": boolean,"code": string,"currency": string,"id": string,"kind": string,"label": string,"unit_cents": number,"updated_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "active"?: boolean,"code": string,"currency"?: string,"id"?: string,"kind": string,"label": string,"unit_cents": number,"updated_at"?: string
                  }
                  Update: {
                    "active"?: boolean,"code"?: string,"currency"?: string,"id"?: string,"kind"?: string,"label"?: string,"unit_cents"?: number,"updated_at"?: string
                  }
                  Relationships: [

                  ]
                },"user_roles": {
                  Row: {
                    "granted_at": string,"granted_by": string | null,"role_code": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "granted_at"?: string,"granted_by"?: string | null,"role_code": string,"user_id": string
                  }
                  Update: {
                    "granted_at"?: string,"granted_by"?: string | null,"role_code"?: string,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "user_roles_granted_by_fkey"
      columns: ["granted_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    },{
      foreignKeyName: "user_roles_role_code_fkey"
      columns: ["role_code"]
isOneToOne: false
      referencedRelation: "roles"
      referencedColumns: ["code"]
    },{
      foreignKeyName: "user_roles_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["user_id"]
    }
                  ]
                }
          }
          Views: {
            [_ in never]: never
          }
          Functions: {
            [_ in never]: never
          }
          Enums: {
            [_ in never]: never
          }
          CompositeTypes: {
            [_ in never]: never
          }
        },"public": {
          Tables: {
            [_ in never]: never
          }
          Views: {
            [_ in never]: never
          }
          Functions: {
            approve_service_offer: {
              Args: { p_quote: string; p_version: number; p_request: string; p_token_hash: string }
              Returns: Json
            }
            resolve_service_offer: { Args: { p_token_hash: string }; Returns: Json }
            approve_service_offer_with_invitation: {
              Args: { p_quote: string; p_version: number; p_request: string; p_token_hash: string; p_confirmed: boolean }
              Returns: Json
            }
            offer_invitation_queue: { Args: Record<PropertyKey, never>; Returns: Json }
            service_offer_payment_options: { Args: { p_quote: string }; Returns: Json }
            service_invoice_details: { Args: { p_invoice: string }; Returns: Json }
            property_directory: { Args: { p_filters?: Json; p_after?: string; p_property?: string }; Returns: Json }
            express_operations: { Args: { p_screening?: string; p_stage?: string; p_offset?: number }; Returns: Json }
            express_price_review: { Args: { p_screening: string }; Returns: Json }
            publish_quotation: { Args: { p_quote: string; p_version: number; p_request: string }; Returns: Json }
            submit_manual_payment: { Args: { p_invoice: string; p_request: string; p_reference: string; p_amount_cents: number; p_paid_at: string; p_evidence_note?: string; p_media_type?: string; p_attachment?: string }; Returns: Json }
            review_manual_payment_evidence: { Args: { p_payment: string }; Returns: Json }
            service_offer_settings: { Args: Record<string, never>; Returns: Json }
            approve_service_offer_settings: { Args: { p_policy: Json; p_enable: boolean; p_confirmed: boolean; p_expected_revision: string; p_request: string }; Returns: Json }
            express_catalog_command: { Args: { p_screening: string; p_version: number; p_request: string; p_availability: string; p_approve?: boolean; p_services?: string[]; p_token_hash?: string; p_override_reason?: string; p_discount_kind?: string; p_discount_value?: number; p_discount_reason?: string; p_revision?: string; p_revision_version?: number }; Returns: Json }
            express_prepare_catalog: { Args: { p_screening: string; p_version: number; p_request: string; p_availability: string; p_prepare?: boolean; p_services?: string[]; p_override_reason?: string; p_discount_kind?: string; p_discount_value?: number; p_discount_reason?: string; p_revision?: string; p_revision_version?: number }; Returns: Json }
            express_price_command: { Args: { p_screening: string; p_version: number; p_request: string; p_action: string; p_property?: string; p_services?: string[]; p_confirmed?: boolean; p_note?: string; p_token_hash?: string; p_service_confirmed?: boolean; p_discount_kind?: string; p_discount_value?: number; p_discount_reason?: string; p_revision?: string; p_revision_version?: number }; Returns: Json }
            express_customer_management: { Args: { p_customer: string }; Returns: Json }
            list_express_customers: { Args: { p_query?: string; p_status?: string; p_cursor?: string; p_limit?: number }; Returns: Json }
            express_screening_command: { Args: { p_screening: string; p_version: number; p_request: string; p_action: string; p_property?: string; p_services?: string[]; p_confirmed?: boolean; p_note?: string; p_token_hash?: string }; Returns: Json }
            express_customer_summary: { Args: Record<PropertyKey, never>; Returns: Json }
            customer_activation_destination: { Args: Record<PropertyKey, never>; Returns: Json }
            service_offer_operations: { Args: Record<PropertyKey, never>; Returns: Json }
            stripe_finance_exceptions: { Args: Record<PropertyKey, never>; Returns: Json }
            service_automation_queue: { Args: { p_filter: string; p_reference: string; p_offset: number }; Returns: Json }
            retry_service_automation_job: { Args: { p_quote: string; p_kind: string }; Returns: boolean }
            stripe_review_exception: { Args: { p_event: string; p_decision: string; p_request: string }; Returns: boolean }
            current_customer_service_offer: { Args: Record<PropertyKey, never>; Returns: string }
            service_document: { Args: { p_invoice: string; p_payment?: string }; Returns: Json }
            "accept_quote":
{ Args: { "p_expected_version": number,"p_quote": string,"p_terms_version": string }; Returns: Json
                           },
"admin_access":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_command":
{ Args: { "p_action": string,"p_id"?: string,"p_key"?: string,"p_payload"?: Json }; Returns: Json
                           },
"admin_dashboard":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"audit_list":
{ Args: { "p_after"?: string,"p_limit"?: number }; Returns: Json
                           },
"billing_command":
{ Args: { "p_action": string,"p_id": string,"p_key": string,"p_payload": Json }; Returns: Json
                           },
"billing_list":
{ Args: { "p_after"?: string,"p_id"?: string,"p_kind": string,"p_limit"?: number }; Returns: Json
                           },
"claim_customer":
{ Args: { "p_invitation": string }; Returns: Json
                           },
"get_case":
{ Args: { "p_id": string }; Returns: Json
                           },
"get_customer":
{ Args: { "p_id": string }; Returns: Json
                           },
"get_screening":
{ Args: { "p_id": string }; Returns: Json
                           },
"inventory_command":
{ Args: { "p_action": string,"p_id": string,"p_key": string,"p_payload": Json }; Returns: Json
                           },
"inventory_list":
{ Args: { "p_after"?: string,"p_case"?: string,"p_kind": string,"p_limit"?: number,"p_query"?: string,"p_state"?: string }; Returns: Json
                           },
"list_cases":
{ Args: { "p_assigned"?: string,"p_cursor"?: string,"p_limit"?: number,"p_query"?: string,"p_status"?: string }; Returns: Json
                           },
"list_customers":
{ Args: { "p_cursor"?: string,"p_limit"?: number,"p_query"?: string,"p_status"?: string }; Returns: Json
                           },
"list_screenings":
{ Args: { "p_assigned"?: string,"p_cursor"?: string,"p_limit"?: number,"p_query"?: string,"p_sort"?: string,"p_status"?: string }; Returns: Json
                           },
"rental_application_read":
{ Args: { p_staff: boolean; p_invoice?: string; p_state?: string; p_query?: string; p_after?: string }; Returns: Json },
"rental_application_command":
{ Args: { p_staff: boolean; p_invoice: string; p_action: string; p_version?: number; p_payload?: Json }; Returns: Json },
"rental_portal_section":
{ Args: { p_section: string }; Returns: Json },
"operations_report":
{ Args: { p_from: string; p_through: string }; Returns: Json },
"staff_management_read":
{ Args: { p_after?: string }; Returns: Json },
"staff_management_command":
{ Args: { p_user: string; p_role: string; p_grant: boolean; p_name?: string }; Returns: boolean },
"staff_directory_read":
{ Args: { p_query?: string; p_role?: string; p_status?: string; p_after?: string; p_staff?: string }; Returns: Json },
"staff_account_manage":
{ Args: { p_staff: string; p_action: string; p_profile?: Json }; Returns: boolean },
"staff_activate":
{ Args: { p_accept?: boolean; p_proof?: string }; Returns: Json },
"account_workspace":
{ Args: Record<PropertyKey, never>; Returns: string },
"staff_account_readiness":
{ Args: { p_staff: string }; Returns: Json },
"staff_invitation_reserve":
{ Args: { p_request: string; p_staff?: string; p_profile?: Json }; Returns: Json },
"staff_invitation_worker":
{ Args: { p_request: string; p_actor: string; p_action: string; p_user?: string }; Returns: Json },
"notification_email_preference":
{ Args: { p_enabled?: boolean }; Returns: boolean },
"customer_invitation_manage":
{ Args: { p_customer: string; p_action?: string; p_request?: string; p_case?: string; p_confirmed?: boolean }; Returns: Json },
"customer_portal_activate":
{ Args: { p_accept?: boolean; p_proof?: string }; Returns: Json },
"communication_settings":
{ Args: { p_test?: boolean }; Returns: Json },
"case_messages_read":
{ Args: { p_staff: boolean; p_case: string }; Returns: Json },
"case_messages_send":
{ Args: { p_staff: boolean; p_case: string; p_message_id: string; p_template: string }; Returns: boolean },
"portal_mark_read":
{ Args: { "p_id": string }; Returns: boolean
                           },
"portal_read":
{ Args: { "p_id"?: string,"p_view": string }; Returns: Json
                           },
"prepare_customer_invite":
{ Args: { "p_customer": string,"p_expected_user": string }; Returns: Json
                           },
"publish_catalog":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"read_admin_settings":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"read_notifications":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"screening_rate_limit":
{ Args: { "p_destination": string,"p_source": string }; Returns: boolean
                           },
"staff_directory":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"submit_screening":
{ Args: { "p_digest": string,"p_key_hash": string,"p_payload": Json,"p_request_id": string }; Returns: Json
                           }
          }
          Enums: {
            [_ in never]: never
          }
          CompositeTypes: {
            [_ in never]: never
          }
        }
}

type DatabaseWithoutInternals = Omit<Database, '__InternalSupabase'>

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
  ? (DefaultSchema["Tables"] & DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
      Row: infer R
    }
    ? R
    : never
  : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
  ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
      Insert: infer I
    }
    ? I
    : never
  : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
  ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
      Update: infer U
    }
    ? U
    : never
  : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never = never
> = DefaultSchemaEnumNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
  ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
  : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never = never
> = PublicCompositeTypeNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
  ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
  : never

export const Constants = {
  "app": {
          Enums: {

          }
        },"public": {
          Enums: {

          }
        }
} as const
