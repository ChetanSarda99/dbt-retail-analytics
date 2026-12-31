with src as (
    select * from {{ ref('clinics') }}
)
select
    upper(trim(clinic_id))        as clinic_id,
    trim(clinic_name)             as clinic_name,
    lower(trim(specialty))        as specialty
from src
